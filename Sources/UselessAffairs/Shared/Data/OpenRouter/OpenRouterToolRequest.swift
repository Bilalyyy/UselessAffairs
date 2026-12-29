import Foundation

/// Both desks use the same free-only routing and a single mandatory tool call.
/// Encode these options before measuring the request against the caller's budget.
enum OpenRouterToolRequest {
    static func encode(
        model: String, instructions: String, input: [String: Any],
        functions: [[String: Any]], outputLimit: Int
    ) throws -> Data {
        let content = try JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
        var payload: [String: Any] = [
            "model": model,
            "messages": [
                ["role": "system", "content": instructions],
                ["role": "user", "content": String(decoding: content, as: UTF8.self)]
            ],
            "tools": functions.map { ["type": "function", "function": $0] as [String: Any] },
            "tool_choice": "required",
            "max_tokens": outputLimit,
            "stream": false,
            "provider": [
                "allow_fallbacks": false,
                "require_parameters": true,
                "max_price": ["prompt": 0, "completion": 0, "request": 0]
            ] as [String: Any]
        ]
        // Nemotron can exhaust the entire output allowance before emitting a tool call.
        // Other model families may reject this parameter when require_parameters is set.
        if model.hasPrefix("nvidia/nemotron-3.5-") {
            payload["reasoning"] = ["enabled": false]
            // NVIDIA's recommended text sampling for both Lightning and Super VL.
            payload["temperature"] = 1.0
            payload["top_p"] = 0.95
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])
    }
}
