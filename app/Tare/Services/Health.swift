import CalorieCore
import HealthKit

/// Apple Health: saves food, water and weight, and reads steps, workouts and weight. Does nothing until the user turns it on.
final class Health {
    private let store = HKHealthStore()
    private var lastChange: Task<Void, Never>?

    /// Asks for access. False when this device has no Health.
    func ask() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let writes: Set<HKSampleType> = Set(foodTypes + [HKQuantityType(.dietaryWater), HKQuantityType(.bodyMass)])
        let reads: Set<HKObjectType> = [
            HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKQuantityType(.bodyMass), HKObjectType.workoutType(),
        ]
        do { try await store.requestAuthorization(toShare: writes, read: reads) } catch { return false }
        return true
    }

    // MARK: Saving

    func save(_ meal: LoggedMeal) async {
        let samples = amounts(meal.meal.total).compactMap { type, unit, amount in
            amount.flatMap { sample(type, $0, unit, at: meal.date, id: meal.id) }
        }
        guard !samples.isEmpty else { return }
        let food = HKCorrelation(
            type: HKCorrelationType(.food), start: meal.date, end: meal.date, objects: Set(samples),
            metadata: [HKMetadataKeyExternalUUID: meal.id.uuidString, HKMetadataKeyFoodType: meal.meal.title])
        await replace(meal.id, foodTypes + [HKCorrelationType(.food)], with: food)
    }

    /// Deletes all that the app ever saved to Health.
    func removeAll() async {
        await lastChange?.value
        let ours = HKQuery.predicateForObjects(from: HKSource.default())
        for type in foodTypes + [HKCorrelationType(.food), HKQuantityType(.dietaryWater), HKQuantityType(.bodyMass)] {
            _ = try? await store.deleteObjects(of: type, predicate: ours)
        }
    }

    func remove(waterId: UUID) async { await remove(waterId, .init(.dietaryWater)) }
    func remove(weightId: UUID) async { await remove(weightId, .init(.bodyMass)) }

    private func remove(_ id: UUID, _ type: HKQuantityType) async {
        guard isAllowed(type) else { return }
        await replace(id, [type], with: nil)
    }

    /// Takes the nutrients away too: Health keeps them when only the meal goes.
    func remove(mealId: UUID) async {
        guard foodTypes.contains(where: isAllowed) else { return }
        await replace(mealId, foodTypes + [HKCorrelationType(.food)], with: nil)
    }

    func save(_ water: Water) async {
        await save(HKQuantityType(.dietaryWater), water.ml, .literUnit(with: .milli), at: water.date, id: water.id)
    }

    func save(_ weight: WeightEntry) async {
        await save(HKQuantityType(.bodyMass), weight.kg, .gramUnit(with: .kilo), at: weight.date, id: weight.id)
    }

    private func save(_ type: HKQuantityType, _ amount: Double, _ unit: HKUnit, at date: Date, id: UUID) async {
        guard let new = sample(type, amount, unit, at: date, id: id) else { return }
        await replace(id, [type], with: new)
    }

    private var foodTypes: [HKSampleType] { amounts(.zero).map { $0.type } }

    /// Nil for what the food did not say.
    private func amounts(_ food: Nutrients) -> [(type: HKQuantityType, unit: HKUnit, amount: Double?)] {
        let milligram = HKUnit.gramUnit(with: .milli)
        return [
            (HKQuantityType(.dietaryEnergyConsumed), .kilocalorie(), food.kcal),
            (HKQuantityType(.dietaryProtein), .gram(), food.protein),
            (HKQuantityType(.dietaryCarbohydrates), .gram(), food.carbs),
            (HKQuantityType(.dietaryFatTotal), .gram(), food.fat),
            (HKQuantityType(.dietaryFiber), .gram(), food.fiber),
            (HKQuantityType(.dietarySugar), .gram(), food.sugar),
            (HKQuantityType(.dietaryFatSaturated), .gram(), food.saturatedFat),
            (HKQuantityType(.dietarySodium), milligram, food.sodium),
        ]
    }

    /// Nil when the user has not allowed this type.
    private func sample(_ type: HKQuantityType, _ amount: Double, _ unit: HKUnit, at date: Date, id: UUID) -> HKSample? {
        guard isAllowed(type), amount.isFinite, amount >= 0 else { return nil }
        // With the sync keys, Health replaces the old one by itself if it could not be deleted, as may happen on a locked phone.
        let metadata: [String: Any] = [
            HKMetadataKeyExternalUUID: id.uuidString, HKMetadataKeySyncIdentifier: "\(id).\(type.identifier)",
            HKMetadataKeySyncVersion: Int(Date.now.timeIntervalSince1970 * 1000),
        ]
        return HKQuantitySample(type: type, quantity: HKQuantity(unit: unit, doubleValue: amount), start: date, end: date, metadata: metadata)
    }

    private func isAllowed(_ type: HKSampleType) -> Bool { store.authorizationStatus(for: type) == .sharingAuthorized }

    /// Deletes what was saved under this id, then saves the new one. Changes wait for each other, so that two quick ones never leave two copies.
    private func replace(_ id: UUID, _ types: [HKSampleType], with new: HKObject?) async {
        let change = Task { [lastChange, store] in
            await lastChange?.value
            let old = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, operatorType: .equalTo, value: id.uuidString)
            for type in types { _ = try? await store.deleteObjects(of: type, predicate: old) }
            if let new { try? await store.save(new) }
        }
        lastChange = change
        await change.value
    }

    // MARK: Reading

    func steps(on day: Day, calendar: Calendar) async -> Int? {
        let query = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: started(on: day, calendar)), options: .cumulativeSum)
        let steps = try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
        return steps.map { Int($0) }
    }

    /// Workouts from other apps. Their ids stay the same, so that none is logged twice.
    func workouts(on day: Day, calendar: Calendar) async -> [Exercise] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(started(on: day, calendar))], sortDescriptors: [SortDescriptor(\.startDate)])
        let workouts = (try? await query.result(for: store)) ?? []
        return workouts.map { workout in
            // Active energy is what the body burned on top of rest.
            let burned = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            return Exercise(
                id: workout.uuid, date: workout.startDate, name: workout.workoutActivityType.title, minutes: workout.duration / 60, met: nil,
                kcal: burned ?? 0)
        }
    }

    /// The newest weigh-in from another app or a scale. Our own are in the diary already.
    func latestWeight(calendar: Calendar) async -> WeightEntry? {
        let notOurs = NSCompoundPredicate(notPredicateWithSubpredicate: HKQuery.predicateForObjects(from: HKSource.default()))
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: notOurs)],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        guard let newest = try? await query.result(for: store).first else { return nil }
        return WeightEntry(id: newest.uuid, date: newest.startDate, kg: newest.quantity.doubleValue(for: .gramUnit(with: .kilo)), calendar: calendar)
    }

    private func started(on day: Day, _ calendar: Calendar) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: day.start(in: calendar), end: day.adding(1).start(in: calendar), options: .strictStartDate)
    }
}

private extension HKWorkoutActivityType {
    /// Health has no names for its activities, so these are ours.
    var title: String {
        switch self {
        case .running: Exercise.Activity.run.title
        case .walking: Exercise.Activity.walking.title
        case .cycling, .handCycling: Exercise.Activity.cycling.title
        case .swimming: Exercise.Activity.swimming.title
        case .hiking: Exercise.Activity.hiking.title
        case .yoga: Exercise.Activity.yoga.title
        case .functionalStrengthTraining, .traditionalStrengthTraining: Exercise.Activity.weightLifting.title
        case .highIntensityIntervalTraining: Exercise.Activity.hiit.title
        case .cardioDance, .socialDance: Exercise.Activity.dancing.title
        case .soccer: Exercise.Activity.soccer.title
        case .basketball: Exercise.Activity.basketball.title
        case .tennis: Exercise.Activity.tennis.title
        case .stairs, .stairClimbing, .stepTraining: Exercise.Activity.stairs.title
        case .rowing: String(localized: "Rowing")
        case .paddleSports: String(localized: "Paddling")
        case .elliptical: String(localized: "Elliptical")
        case .pilates: String(localized: "Pilates")
        case .coreTraining: String(localized: "Core training")
        case .crossTraining: String(localized: "Cross training")
        case .mixedCardio: String(localized: "Cardio")
        case .flexibility: String(localized: "Stretching")
        case .jumpRope: String(localized: "Jump rope")
        case .boxing, .kickboxing: String(localized: "Boxing")
        case .martialArts: String(localized: "Martial arts")
        case .climbing: String(localized: "Climbing")
        case .crossCountrySkiing, .downhillSkiing: String(localized: "Skiing")
        case .snowboarding: String(localized: "Snowboarding")
        case .skatingSports: String(localized: "Skating")
        case .surfingSports: String(localized: "Surfing")
        case .volleyball: String(localized: "Volleyball")
        case .baseball: String(localized: "Baseball")
        case .badminton: String(localized: "Badminton")
        case .pickleball: String(localized: "Pickleball")
        case .squash: String(localized: "Squash")
        case .tableTennis: String(localized: "Table tennis")
        case .golf: String(localized: "Golf")
        default: String(localized: "Workout")
        }
    }
}
