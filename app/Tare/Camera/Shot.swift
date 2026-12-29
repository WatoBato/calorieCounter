import CalorieCore
import ImageIO
import PhotosUI
import SwiftUI

/// Pictures of one meal, ready to send. `image` is the first, for the screen.
struct Shot {
    let photos: [MealPhoto]
    let image: UIImage

    init?(_ picture: Data) async {
        guard let jpeg = await smallJpeg(picture) else { return nil }
        self.init(jpegs: [jpeg])
    }

    /// Nil when one of them can't be opened, so that no part of a meal goes missing unseen.
    init?(_ items: [PhotosPickerItem]) async {
        var jpegs: [Data] = []
        // One at a time: a raw picture can take 100 MB.
        for item in items {
            guard let picture = try? await item.loadTransferable(type: Data.self), let jpeg = await smallJpeg(picture) else { return nil }
            jpegs.append(jpeg)
        }
        self.init(jpegs: jpegs)
    }

    private init?(jpegs: [Data]) {
        guard let first = jpegs.first, let image = UIImage(data: first) else { return nil }
        self.image = image
        photos = jpegs.map { MealPhoto(data: $0, mediaType: .jpeg) }
    }
}

/// An upright JPEG of at most 2000 pixels on the long side, without the place it was taken. Nil when the data is no picture.
@concurrent func smallJpeg(_ picture: Data) async -> Data? {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2000,
    ]
    guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
}
