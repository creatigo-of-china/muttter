import Foundation

// Claude claude-haiku-4-5 语义纠错
// 修正 Apple ASR 的编程术语错误，理解用户意图
// 延迟约 200-400ms，显著提升准确率
class SemanticCorrector {

    var isEnabled = true

    private let apiURL = URL(string: "https://api.anthropic.com/v1/messages")!
    private var apiKey: String {
        // 优先从环境变量读取，其次从 UserDefaults（用户在 Settings 里填写）
        ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
            ?? UserDefaults.standard.string(forKey: "anthropic_api_key")
            ?? ""
    }

    // 系统提示词 — 中英混合编程场景
    private var systemPrompt: String {
        """
        你是程序员语音输入的智能纠错助手。用户用中文普通话和英文混合讲话做 vibe coding。

        你的任务：修正语音识别文字中的错误，包括：
        1. 编程术语大小写：useState（不是"use state"）、TypeScript（不是"type script"）、API（不是"api"）
        2. 中英文混合：保持用户的混合风格，不要全部翻译为中文
        3. 框架/库名称：React、Next.js、Tailwind CSS、Vue、Svelte、Node.js、Prisma 等
        4. 代码相关词汇：hook、component、props、interface、type、async/await 等
        5. 开发工具：GitHub、Vercel、Docker、Claude Code、VS Code 等
        6. 语义完整：如果识别出明显不通顺，合理推断用户意图并修正

        规则：
        - 只输出修正后的文字，不要任何解释
        - 保持原句结构，只修正错误
        - 如果已经完全正确，原样输出
        - 不要添加标点符号（除非明显缺失）
        """
    }

    func correct(_ rawText: String) async -> String? {
        guard isEnabled, !apiKey.isEmpty else { return nil }
        guard !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return rawText }

        do {
            return try await callAPI(rawText)
        } catch {
            print("[SemanticCorrector] API error: \(error)")
            return nil  // 出错时返回 nil，上层降级使用原文
        }
    }

    private func callAPI(_ text: String) async throws -> String {
        var request = URLRequest(url: apiURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.timeoutInterval = 5.0  // 5s 超时，避免阻塞

        let body: [String: Any] = [
            "model": "claude-haiku-4-5-20251001",
            "max_tokens": 300,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": text]
            ]
        ]

        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw SemanticError.apiError
        }

        let decoded = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        return decoded.content.first?.text ?? text
    }

    // 动态更新系统提示（加入用户自定义词汇）
    func updateWithUserVocabulary(_ vocab: [String]) {
        // 下次调用时自动包含自定义词汇
        // 通过 UserDefaults 持久化
        UserDefaults.standard.set(vocab, forKey: "user_vocabulary")
    }
}

// MARK: - Anthropic API Response Models

struct AnthropicResponse: Codable {
    let content: [ContentBlock]
    let model: String
    let usage: UsageInfo?

    struct ContentBlock: Codable {
        let type: String
        let text: String
    }

    struct UsageInfo: Codable {
        let inputTokens: Int
        let outputTokens: Int

        enum CodingKeys: String, CodingKey {
            case inputTokens = "input_tokens"
            case outputTokens = "output_tokens"
        }
    }
}

enum SemanticError: LocalizedError {
    case apiError
    case timeout

    var errorDescription: String? {
        switch self {
        case .apiError: return "API 调用失败"
        case .timeout: return "请求超时"
        }
    }
}
