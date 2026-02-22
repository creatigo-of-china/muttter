import Foundation

// 个人学习适配层
// 累积用户的纠错记录，下次自动替换
// 数据本地持久化，永不丢失
class PersonalAdapter {

    private let storageURL: URL
    private var corrections: [Correction] = []
    private var history: [String] = []

    struct Correction: Codable {
        let heard: String      // ASR 识别的原文
        var meant: String      // 用户纠正为的内容
        var count: Int         // 纠错次数（越多越可信）
        var lastUsed: Date

        var confidence: Double {
            // count 越多置信度越高，最高 1.0
            min(Double(count) / 5.0, 1.0)
        }
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Muttter")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        storageURL = dir.appendingPathComponent("corrections.json")
        load()
    }

    // 应用所有纠错到识别文字
    func apply(_ text: String) -> String {
        var result = text

        // 按置信度排序，高置信度先应用
        let sorted = corrections.sorted { $0.confidence > $1.confidence }

        for correction in sorted {
            // 大小写不敏感匹配，精确替换
            result = result.replacingOccurrences(
                of: correction.heard,
                with: correction.meant,
                options: [.caseInsensitive]
            )
        }

        return result
    }

    // 记录一次用户纠错（学习）
    func recordCorrection(heard: String, meant: String) {
        if let index = corrections.firstIndex(where: {
            $0.heard.lowercased() == heard.lowercased()
        }) {
            corrections[index].meant = meant
            corrections[index].count += 1
            corrections[index].lastUsed = Date()
        } else {
            corrections.append(Correction(
                heard: heard,
                meant: meant,
                count: 1,
                lastUsed: Date()
            ))
        }

        save()
    }

    func addToHistory(_ text: String) {
        history.insert(text, at: 0)
        if history.count > 50 { history.removeLast() }
    }

    func getHistory() -> [String] { history }

    // MARK: - Persistence

    private func save() {
        do {
            let data = try JSONEncoder().encode(corrections)
            try data.write(to: storageURL)
        } catch {
            print("[PersonalAdapter] Save error: \(error)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        corrections = (try? JSONDecoder().decode([Correction].self, from: data)) ?? []
    }

    // MARK: - Debug

    func allCorrections() -> [Correction] { corrections }
    func clearCorrections() {
        corrections.removeAll()
        save()
    }
}
