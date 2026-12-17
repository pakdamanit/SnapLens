/// One scroll request at a time. Time thresholds are independent of frame rate.
struct ScrollDriver {
    enum Action: Equatable { case wait, scroll(Int), manual, finish }

    private var step: Int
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
            // Never reverse blindly: the user may have changed windows, or
            // lazy-loaded content may have replaced part of the viewport.
            return now - (lostSince ?? now) >= 1.0 ? .manual : .wait
        case .appended, .scrolledUp:
            if case .appended = status { progress = true }
            moved = true
            lastChange = now
            idleRequests = 0
            lostSince = nil
            return .wait
        case .unchanged:
            if lostSince != nil {
                step = max(1, step / 2)
                lostSince = nil
                lastChange = now
            }
            guard now - lastChange >= 0.18 else { return .wait }
            if !moved {
                guard now - lastRequest >= 0.65 else { return .wait }
                idleRequests += 1
                if idleRequests >= 3 { return progress ? .finish : .manual }
                step = max(1, step / 2)
            }
        }
        lastRequest = now
        lastChange = now
        moved = false
        return .scroll(step)
    }
}
