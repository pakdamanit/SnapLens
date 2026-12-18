/// One scroll request at a time. Time thresholds are independent of frame rate.
struct ScrollDriver {
    enum Action: Equatable { case wait, scroll(Int), manual, finish }

    private var step: Int
    private var rewindBudget = 0
    private var recoveryCount = 0
    private var recovering = false
    private var lastRequest = 0.0
    private var lastChange = 0.0
    private var lostSince: Double?
    private var idleRequests = 0
    private var progress = false
    private var moved = false

    init(step: Int) { self.step = step }

    mutating func next(_ status: ScrollStitcher.Status, now: Double) -> Action {
        switch status {
        case .first:
            break
        case .lost:
            if lostSince == nil { lostSince = now }
            guard let since = lostSince, now - since >= 0.45 else { return .wait }
            // Only undo movement requested since the last accepted frame.
            guard rewindBudget > 0, recoveryCount < 6 else { return .manual }
            let back = min(rewindBudget, max(1, (step + 1) / 2))
            rewindBudget -= back
            lostSince = now
            recovering = true
            return .scroll(-back)
        case .appended, .scrolledUp:
            if recovering {
                recoveryCount += 1
                step = max(1, step / 2)
                recovering = false
            } else if case .appended = status {
                recoveryCount = 0
            }
            if case .appended = status { progress = true }
            rewindBudget = 0
            moved = true
            lastChange = now
            idleRequests = 0
            lostSince = nil
            return .wait
        case .unchanged:
            if lostSince != nil {
                if recovering {
                    recoveryCount += 1
                    step = max(1, step / 2)
                    recovering = false
                }
                rewindBudget = 0
                moved = true
                lostSince = nil
                lastChange = now
            }
            guard now - lastChange >= 0.06 else { return .wait }
            if !moved {
                guard now - lastRequest >= 0.28 else { return .wait }
                idleRequests += 1
                if idleRequests >= 3 {
                    rewindBudget = 0
                    return progress ? .finish : .manual
                }
                step = max(1, step / 2)
            }
        }
        lastRequest = now
        lastChange = now
        moved = false
        rewindBudget = step
        return .scroll(step)
    }

    /// Ease in and out while preserving the exact signed point count.
    static func pulses(for points: Int) -> [Int] {
        let count = min(5, abs(points))
        guard count > 0 else { return [] }
        var previous = 0
        return (1...count).compactMap { index in
            let t = Double(index) / Double(count)
            let position = Int((Double(points) * t * t * (3 - 2 * t)).rounded())
            defer { previous = position }
            return position == previous ? nil : position - previous
        }
    }
}
