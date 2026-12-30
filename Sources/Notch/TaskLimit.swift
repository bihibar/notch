extension Task where Failure == Never {
    /// What it comes to, or nil if that takes longer. It carries on either way.
    func value(within limit: Duration) async -> Success? {
        await withCheckedContinuation { (done: CheckedContinuation<Success?, Never>) in
            let once = Once(done)
            Task<Void, Never> { once.resume(await value) }
            Task<Void, Never> { try? await Task<Never, Never>.sleep(for: limit); once.resume(nil) }
        }
    }
}

private actor Once<Value: Sendable> {
    private var waiting: CheckedContinuation<Value?, Never>?
    init(_ waiting: CheckedContinuation<Value?, Never>) { self.waiting = waiting }
    nonisolated func resume(_ value: Value?) { Task { await answer(value) } }
    private func answer(_ value: Value?) { waiting?.resume(returning: value); waiting = nil }
}
