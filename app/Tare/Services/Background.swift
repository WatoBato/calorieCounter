import BackgroundTasks
import CalorieCore

/// Counts waiting meals while the app is closed, when iOS allows it.
enum Background {
    private static let id = "\(Bundle.main.bundleIdentifier ?? "").count"

    /// Call once, before the app has finished launching. Also lets notices and the Control Center button open their screens.
    static func register(_ model: AppModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { task in
            MainActor.assumeIsolated { count(model, in: task) }
        }
        Notices.openToday(in: model)
        OpenCamera.open = { model.open(.camera) }
    }

    /// Asks iOS to wake the app when the queue can go on.
    static func scheduleNext(_ queue: MealQueue) {
        guard queue.meals.contains(where: { $0.problem == nil }) else { return BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: id) }
        let request = BGAppRefreshTaskRequest(identifier: id)
        let soon = Date.now.addingTimeInterval(60)
        request.earliestBeginDate = queue.inHand.isEmpty ? queue.pausedUntil ?? soon : soon
        // Fails when the user has turned background refresh off. The queue then goes on when the app opens.
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func count(_ model: AppModel, in task: BGTask) {
        // The run schedules again when it ends. This is for when iOS stops it before that.
        scheduleNext(model.queue)
        let work = Task {
            await model.finishRun()
            if !Task.isCancelled { task.setTaskCompleted(success: true) }
        }
        task.expirationHandler = {
            work.cancel()
            task.setTaskCompleted(success: false)
        }
    }
}
