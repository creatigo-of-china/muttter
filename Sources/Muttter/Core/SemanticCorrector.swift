import Foundation
import Security

// Gemini 2.0 Flash 语义纠错
// 修正 Apple ASR 的编程术语错误，理解用户意图
// 延迟约 150-300ms，gemini-2.0-flash 是最快最便宜的模型
class SemanticCorrector {

    var isEnabled = true

    // gemini-2.0-flash: 快速，适合高频短文本纠错
    private let model = "gemini-2.0-flash"
    private var apiURL: URL {
        URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent?key=\(apiKey)")!
    }

    private var apiKey: String {
        // 优先 Keychain（安全存储），其次 UserDefaults（Settings 界面填写）
        keychainGet(service: "muttter-api", account: "gemini")
            ?? UserDefaults.standard.string(forKey: "gemini_api_key")
            ?? ""
    }

    private var systemPrompt: String {
        let userVocab = (UserDefaults.standard.array(forKey: "user_vocabulary") as? [String] ?? []).joined(separator: ", ")
        return """
        你是程序员语音输入的智能纠错助手。用户用中文普通话和英文混合讲话做 vibe coding。

        你的任务：修正语音识别文字中的错误，包括：
        1. 编程术语大小写：useState（不是"use state"）、TypeScript（不是"type script"）、API、React、Next.js
        2. 中英文混合：保持用户的混合风格，不要全部翻译
        3. 框架/库：React、Next.js、Tailwind、Vue、Svelte、Node.js、Prisma、Supabase 等
        4. 代码词汇：hook、component、props、interface、async/await、Promise 等
        5. 工具：GitHub、Vercel、Docker、Claude Code、VS Code、Cursor 等
        6. 如果已完全正确，原样输出\(userVocab.isEmpty ? "" : "\n7. 用户自定义词汇：\(userVocab)")

        规则：只输出修正后的文字，不要任何解释或标点。
        """
    }

    func correct(_ rawText: String) async -> String? {
        guard isEnabled, !apiKey.isEmpty else { return nil }
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return rawText }

        do {
            return try await callGemini(rawText)
        } catch {
            print("[SemanticCorrector] Gemini error: \(error)")
            return nil
        }
    }

    // MARK: - Gemini API

    private func callGemini(_ text: String) async throws -> String {
        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 5.0

        let body: [String: Any] = [
            "system_instruction": [
                "parts": [["text": systemPrompt]]
            ],
            "contents": [
                ["role": "user", "parts": [["text": text]]]
            ],
            "generationConfig": [
                "maxOutputTokens": 300,
                "temperature": 0,        // 确定性输出，不要随机创作
                "topP": 0.95
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let http = response as? HTTPURLResponse else { throw GeminiError.invalidResponse }

        if http.statusCode != 200 {
            let errStr = String(data: data, encoding: .utf8) ?? "unknown"
            print("[SemanticCorrector] HTTP \(http.statusCode): \(errStr)")
            throw GeminiError.apiError(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(GeminiResponse.self, from: data)
        guard let text = decoded.candidates.first?.content.parts.first?.text else {
            throw GeminiError.emptyResponse
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Keychain

    private func keychainGet(service: String, account: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func keychainSave(service: String, account: String, value: String) {
        let data = value.data(using: .utf8)!
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: data
        ]
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query as CFDictionary, nil)
    }
}

// MARK: - Gemini Response Models

struct GeminiResponse: Codable {
    let candidates: [Candidate]

    struct Candidate: Codable {
        let content: Content
    }

    struct Content: Codable {
        let parts: [Part]
        let role: String?
    }

    struct Part: Codable {
        let text: String
    }
}

enum GeminiError: LocalizedError {
    case invalidResponse
    case apiError(Int)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "无效响应"
        case .apiError(let code): return "Gemini API 错误 \(code)"
        case .emptyResponse: return "返回内容为空"
        }
    }
}
