import Foundation

enum Verification: String, CaseIterable, Codable, Sendable {
    case unchecked, size, standard, strict

    var title: String {
        switch self {
        case .unchecked: "不校验"
        case .size: "仅校验大小"
        case .standard: "标准 · 回读目标"
        case .strict: "严格 · 重读两端"
        }
    }
    var readsContent: Bool { self == .standard || self == .strict }
    var status: ResultRow.Status {
        switch self {
        case .unchecked: .unchecked
        case .size: .sizeOnly
        case .standard, .strict: .copied
        }
    }
    var statuses: [ResultRow.Status] { [status, .skipped, .failed] }
    var detail: String {
        switch self {
        case .unchecked: "不回读内容。仍检查写入、文件身份和提交结果。"
        case .size: "只核对文件大小，无法发现等长内容损坏。"
        case .standard: "回读目标，与传输时记录的 SHA-256 比较。"
        case .strict: "再读来源和目标，逐块核对 SHA-256。"
        }
    }
}
