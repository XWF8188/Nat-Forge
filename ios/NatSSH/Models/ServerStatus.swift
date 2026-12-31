import Foundation

/// 一台 VPS 的实时状态（SSH 读 /proc 采集，不在服务器装任何东西）。
struct ServerStatus: Equatable, Codable, Sendable {
    var osName: String = ""
    var uptimeSeconds: Int = 0
    var load1: Double = 0
    var load5: Double = 0
    var load15: Double = 0
    var cores: Int = 0
    var cpuPercent: Double = 0
    var memTotalKB: Int = 0
    var memAvailableKB: Int = 0
    var diskTotalKB: Int = 0
    var diskUsedKB: Int = 0
    /// df 的可用空间（不含 root 预留块）；0 = 旧探针没采到，百分比退回 used/total
    var diskAvailKB: Int = 0
    var netRxBytesPerSec: Double = 0
    var netTxBytesPerSec: Double = 0
    var netRxTotalBytes: Int64 = 0
    var netTxTotalBytes: Int64 = 0

    var memUsedKB: Int { max(memTotalKB - memAvailableKB, 0) }
    var memPercent: Double {
        memTotalKB > 0 ? Double(memUsedKB) / Double(memTotalKB) * 100 : 0
    }
    var diskPercent: Double {
        // 与 df 的 Use% 同口径：used/(used+avail)，不把 root 预留块算进分母，
        // 否则小盘预留 5% 时永远显示不满、和 df 对不上
        let denominator = diskAvailKB > 0
            ? Double(diskUsedKB) + Double(diskAvailKB)
            : Double(diskTotalKB)
        guard denominator > 0 else { return 0 }
        return min(max(Double(diskUsedKB) / denominator * 100, 0), 100)
    }

    /// 采集命令：读两次 /proc/stat 和 /proc/net/dev（间隔 1 秒）算 CPU% 和网速，
    /// 其余一次读完。纯 sh 语法，Alpine/Debian/Ubuntu 都能跑，不装任何东西。
    /// net 用 printf %.0f：Debian 的 mawk 对大累计字节数默认科学计数法输出，解析会失败变 0。
    /// 老内核（<3.14）没有 MemAvailable：用 MemFree+Buffers+Cached+SReclaimable-Shmem
    /// 近似可用内存（free 命令同口径），否则 mem 只剩总数、内存占用恒显 100%。
    static let probeCommand = """
    os=$(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")
    [ -z "$os" ] && os=$(uname -sr)
    echo "os=$os"
    echo "uptime=$(cut -d. -f1 /proc/uptime)"
    echo "load=$(cut -d' ' -f1-3 /proc/loadavg)"
    echo "cores=$(grep -c ^processor /proc/cpuinfo)"
    awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} /^MemFree:/{f=$2} /^Buffers:/{b=$2} /^Cached:/{c=$2} /^SReclaimable:/{sr=$2} /^Shmem:/{sh=$2} END{if(a==""){a=f+b+c+sr-sh; if(a<0)a=0; if(t>0&&a>t)a=t} print "mem=" t " " a}' /proc/meminfo
    df -Pk / | awk 'NR==2{print "disk=" $2 " " $3 " " $4}'
    echo "cpu1=$(head -1 /proc/stat)"
    awk 'NR>2{gsub(":","",$1); if($1!="lo"){rx+=$2; tx+=$10}} END{printf "net1=%.0f %.0f\\n", rx, tx}' /proc/net/dev
    sleep 1
    echo "cpu2=$(head -1 /proc/stat)"
    awk 'NR>2{gsub(":","",$1); if($1!="lo"){rx+=$2; tx+=$10}} END{printf "net2=%.0f %.0f\\n", rx, tx}' /proc/net/dev
    """

    /// 解析 probeCommand 的 key=value 输出。缺字段时对应值保持 0，不报错。
    static func parse(_ output: String) -> ServerStatus {
        var status = ServerStatus()
        var cpu1: [Int64] = []
        var cpu2: [Int64] = []
        var net1: [Int64] = []
        var net2: [Int64] = []

        for line in output.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq])
            let value = String(line[line.index(after: eq)...])
                .trimmingCharacters(in: .whitespaces)
            let numbers = value.split(separator: " ").compactMap { Double($0) }
            // 输出被污染/截断时数字可能天文大：Int(Double) 超界直接崩，先钳制
            func safeInt(_ number: Double?) -> Int {
                guard let number, number.isFinite else { return 0 }
                return Int(min(max(number, 0), 9_007_199_254_740_992))
            }
            switch key {
            case "os":
                status.osName = value
            case "uptime":
                status.uptimeSeconds = safeInt(numbers.first)
            case "load":
                if numbers.count >= 3 {
                    status.load1 = numbers[0]
                    status.load5 = numbers[1]
                    status.load15 = numbers[2]
                }
            case "cores":
                status.cores = safeInt(numbers.first)
            case "mem":
                if !numbers.isEmpty {
                    status.memTotalKB = safeInt(numbers[0])
                    // 只有总数没有可用数（旧探针/截断）：可用按总数计，
                    // 显示 0% 已用也比误报 100% 好；有可用数则钳到 [0, 总数]
                    status.memAvailableKB = numbers.count >= 2
                        ? min(safeInt(numbers[1]), status.memTotalKB)
                        : status.memTotalKB
                }
            case "disk":
                if numbers.count >= 2 {
                    status.diskTotalKB = safeInt(numbers[0])
                    status.diskUsedKB = safeInt(numbers[1])
                    if numbers.count >= 3 {
                        status.diskAvailKB = safeInt(numbers[2])
                    }
                }
            case "cpu1":
                cpu1 = value.split(separator: " ").dropFirst().compactMap { Int64($0) }
            case "cpu2":
                cpu2 = value.split(separator: " ").dropFirst().compactMap { Int64($0) }
            case "net1":
                net1 = value.split(separator: " ").compactMap { Int64($0) }
            case "net2":
                net2 = value.split(separator: " ").compactMap { Int64($0) }
            default:
                break
            }
        }

        // CPU%：两次采样之间非 idle 时间占比（idle 是第 4 列，iowait 第 5 列也算空闲）。
        // 总量只加前 8 列（user..steal）：第 9/10 列 guest/guest_nice 已包含在
        // user/nice 里，全加会重复计、把忙碌占比压低。用 Double 求和防 Int64 溢出。
        if cpu1.count >= 5, cpu2.count >= 5 {
            func total(_ fields: [Int64]) -> Double {
                fields.prefix(8).reduce(0) { $0 + Double($1) }
            }
            func idle(_ fields: [Int64]) -> Double {
                Double(fields[3]) + Double(fields[4])
            }
            let totalDiff = total(cpu2) - total(cpu1)
            if totalDiff > 0 {
                let busy = 1.0 - (idle(cpu2) - idle(cpu1)) / totalDiff
                status.cpuPercent = min(max(busy * 100, 0), 100)
            }
        }

        if net1.count >= 2, net2.count >= 2 {
            // Double 做差防 Int64 溢出（计数器回绕/输出污染时不崩）
            status.netRxBytesPerSec = max(Double(net2[0]) - Double(net1[0]), 0)
            status.netTxBytesPerSec = max(Double(net2[1]) - Double(net1[1]), 0)
            status.netRxTotalBytes = net2[0]
            status.netTxTotalBytes = net2[1]
        }

        return status
    }

    // MARK: - 显示格式

    static func formatBytes(_ bytes: Double) -> String {
        let units = ["B", "K", "M", "G", "T"]
        var value = bytes
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        if unit == 0 { return "\(Int(value)) B" }
        return value >= 100
            ? "\(Int(value.rounded())) \(units[unit])"
            : String(format: "%.1f %@", value, units[unit])
    }

    static func formatKB(_ kb: Int) -> String {
        formatBytes(Double(kb) * 1024)
    }

    var uptimeText: String {
        let days = uptimeSeconds / 86400
        let hours = (uptimeSeconds % 86400) / 3600
        let minutes = (uptimeSeconds % 3600) / 60
        if days > 0 { return L10n.cf("status.uptimeDH", days, hours) }
        if hours > 0 { return L10n.cf("status.uptimeHM", hours, minutes) }
        return L10n.cf("status.uptimeM", minutes)
    }
}
