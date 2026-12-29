import CalorieCore
import SwiftUI

/// Looks up a scanned barcode and shows the product.
struct BarcodeView: View {
    let barcode: Barcode
    /// Goes back to the camera, for a photo of the label.
    let scanLabel: () -> Void
    @Environment(AppModel.self) private var model
    @State private var answer: Answer?

    private enum Answer {
        case product(Draft, warning: ProductWarning?)
        case missing(LocalizedStringKey)
        case failed(LocalizedStringKey)
    }

    var body: some View {
        Group {
            switch answer {
            case nil: ProgressView().controlSize(.large)
            case .product(let draft, let warning)?:
                MealView(draft: draft, isNew: true).safeAreaInset(edge: .bottom, spacing: 0) { note(warning) }
            case .missing(let line)?:
                LabelNotice(icon: .barcode, line: line) {
                    WideButton("Scan the label", action: scanLabel)
                    WideButton("Search", isMain: false) { model.cover = .search(.recent) }
                }
            case .failed(let line)?:
                LabelNotice(icon: .barcode, line: line) {
                    WideButton("Try again") {
                        answer = nil
                        Task { await lookUp() }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.base)
        .navigationBarTitleDisplayMode(.inline)
        .task { if answer == nil { await lookUp() } }
    }

    @ViewBuilder private func note(_ warning: ProductWarning?) -> some View {
        if let warning {
            Text(warning.text).smallStyle().multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.top, 8).background(.base)
        }
    }

    private func lookUp() async {
        do {
            let product = try await ProductLookup { try await URLSessionTransport().send($0) }.product(for: barcode)
            guard let product else { return answer = .missing("This barcode is not listed.") }
            guard let per100 = product.per100 ?? product.perServing else { return answer = .missing("This product has no nutrition facts.") }
            let draft = await draft(product, per100: per100)
            // The rest only says what was left out.
            let doubts: [ProductWarning] = [.basisRepaired, .energyRepaired, .energyMismatch, .servingMismatch, .macroMissing, .energyMissing, .sodiumHigh]
            answer = .product(draft, warning: doubts.first(where: product.warnings.contains))
        } catch {
            guard !Task.isCancelled else { return }
            let offline: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed]
            let isOffline = (error as? URLError).map { offline.contains($0.code) } ?? false
            answer = .failed(isOffline ? "You are offline." : "The product list does not answer. Try again in a minute.")
        }
    }

    private func draft(_ product: Product, per100: Nutrients) async -> Draft {
        // When the figures are for a serving of unknown weight, that serving counts as 100 g.
        let grams = product.per100 == nil ? 100 : product.servingGrams ?? 100
        let meal = MealAnalysis(
            name: title(product), grams: grams, per100: per100, source: .barcode(code: product.code, url: product.sourceUrl.absoluteString),
            kind: product.isLiquid ? .drink : .food)
        return Draft(meal: model.newMeal(meal, origin: .barcode), photo: await picture(product))
    }

    /// "Skyr" says little by itself, so the brand goes before a short name.
    private func title(_ product: Product) -> String {
        guard let brand = product.brand, product.name.count < 20, !product.name.localizedCaseInsensitiveContains(brand) else { return product.name }
        return "\(brand) \(product.name)"
    }

    /// The photo of the product, when it comes fast enough.
    private func picture(_ product: Product) async -> Data? {
        guard let url = product.imageUrl, let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 4)),
              UIImage(data: data) != nil
        else { return nil }
        return data
    }
}
