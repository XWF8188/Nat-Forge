import UIKit

/// 切后台保活：流式回复 / SSH 执行期间申请系统后台时间，
/// 避免一锁屏或切 App 就被系统挂起导致连接中断。
/// 注意边界：iOS 给的后台时间有限（通常约 30 秒量级，以系统 backgroundTimeRemaining 为准），
/// 长任务仍可能被系统终止；过期回调里必须及时 end，否则 App 会被杀。
///
/// 状态机（锁保护，begin/end/过期回调任意线程交错都不漏 end、不重复 begin）：
/// idle → beginning(gen) → active(gen, id) → idle。
/// begin 进行中收到 end/过期：记 endPending(gen)，begin 拿到 id 后立刻 end 它，
/// 不会出现「过期回调先到、id 后赋值、任务永远没人 end」。
final class BackgroundTaskKeeper: @unchecked Sendable {
    private enum State {
        case idle
        case beginning(Int)
        case endPending(Int)
        case active(Int, UIBackgroundTaskIdentifier)
    }

    private let lock = NSLock()
    private var state: State = .idle
    private var generation = 0

    func begin(name: String) {
        lock.lock()
        guard case .idle = state else {
            lock.unlock()
            return
        }
        generation += 1
        let gen = generation
        state = .beginning(gen)
        lock.unlock()

        let id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // 系统给的后台时间用完：立刻结束任务，App 随后会被挂起（不是崩溃）
            self?.expire(generation: gen)
        }

        lock.lock()
        switch state {
        case .beginning(let current) where current == gen:
            state = id == .invalid ? .idle : .active(gen, id)
            lock.unlock()
        case .endPending(let current) where current == gen:
            // begin 期间已收到 end/过期：这个 id 没人再 end，现在就结束它
            state = .idle
            lock.unlock()
            if id != .invalid {
                UIApplication.shared.endBackgroundTask(id)
            }
        default:
            // 状态已被更新的 begin/end 接管（理论上不会发生，兜底不漏 end）
            lock.unlock()
            if id != .invalid {
                UIApplication.shared.endBackgroundTask(id)
            }
        }
    }

    func end() {
        lock.lock()
        switch state {
        case .idle, .endPending:
            lock.unlock()
        case .beginning(let gen):
            state = .endPending(gen)
            lock.unlock()
        case .active(_, let id):
            state = .idle
            lock.unlock()
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    /// 过期回调只结束自己那一代任务，不误杀之后新 begin 的任务。
    private func expire(generation gen: Int) {
        lock.lock()
        switch state {
        case .beginning(let current) where current == gen:
            state = .endPending(gen)
            lock.unlock()
        case .active(let current, let id) where current == gen:
            state = .idle
            lock.unlock()
            UIApplication.shared.endBackgroundTask(id)
        default:
            lock.unlock()
        }
    }

    deinit { end() }
}
