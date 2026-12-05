import Testing
@testable import pockterm

@Test @MainActor func anthropicDecodesTextDeltasOnly() {
    let d = StreamDecoder(provider: .anthropic)
    let delta = #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Hello"}}"#
    #expect(d.events(from: delta) == [.text("Hello")])
    #expect(d.events(from: "event: content_block_delta") == [])
    #expect(d.events(from: #"data: {"type":"message_stop"}"#) == [])
}

@Test @MainActor func openAIDecodesContentAndIgnoresDone() {
    let d = StreamDecoder(provider: .openai)
    #expect(d.events(from: #"data: {"choices":[{"delta":{"content":"Hi"}}]}"#) == [.text("Hi")])
    #expect(d.events(from: "data: [DONE]") == [])
    #expect(d.events(from: "") == [])
}

@Test @MainActor func concatenatesAStream() {
    let d = StreamDecoder(provider: .openai)
    let lines = [
        #"data: {"choices":[{"delta":{"content":"Hel"}}]}"#,
        #"data: {"choices":[{"delta":{"content":"lo"}}]}"#,
        "data: [DONE]",
    ]
    let text = lines.flatMap { d.events(from: $0) }.compactMap { event -> String? in
        if case .text(let t) = event { return t }
        return nil
    }.joined()
    #expect(text == "Hello")
}

@Test @MainActor func openAIAssemblesStreamedToolCallFragments() {
    let decoder = StreamDecoder(provider: .openai)
    var events: [AIStreamEvent] = []
    let lines = [
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"run_command","arguments":""}}]}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"comm"}}]}}]}"#,
        #"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"and\":\"ls\"}"}}]}}]}"#,
        #"data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}"#,
        "data: [DONE]",
    ]
    for line in lines { events += decoder.events(from: line) }
    events += decoder.finish()
    #expect(events == [.toolCall(ToolCall(id: "c1", name: "run_command",
                                          argumentsJSON: #"{"command":"ls"}"#))])
}

@Test @MainActor func anthropicAssemblesToolUseBlocks() {
    let decoder = StreamDecoder(provider: .anthropic)
    var events: [AIStreamEvent] = []
    let lines = [
        #"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"c9","name":"read_file"}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"path\":"}}"#,
        #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"/etc/hosts\"}"}}"#,
        #"data: {"type":"content_block_stop","index":1}"#,
    ]
    for line in lines { events += decoder.events(from: line) }
    #expect(events == [.toolCall(ToolCall(id: "c9", name: "read_file",
                                          argumentsJSON: #"{"path":"/etc/hosts"}"#))])
}

@Test @MainActor func textDeltasStillFlowAsEvents() {
    let decoder = StreamDecoder(provider: .openai)
    let line = #"data: {"choices":[{"delta":{"content":"hi"}}]}"#
    #expect(decoder.events(from: line) == [.text("hi")])
}

/// Gemini's OpenAI-compatible stream sends each tool call whole and may leave
/// out `index`. Two calls in one turn must stay two calls.
@Test @MainActor func unindexedToolCallsStaySeparate() {
    let d = StreamDecoder(provider: .google)
    _ = d.events(from: #"data: {"choices":[{"delta":{"role":"assistant","tool_calls":[{"id":"a","type":"function","function":{"name":"run_command","arguments":"{\"command\":\"ls\"}"}}]}}]}"#)
    _ = d.events(from: #"data: {"choices":[{"delta":{"tool_calls":[{"id":"b","type":"function","function":{"name":"run_command","arguments":"{\"command\":\"pwd\"}"}}]}}]}"#)
    // Gemini ends a tool turn with "stop", so the calls come out at stream end.
    #expect(d.events(from: #"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#) == [])
    #expect(d.finish() == [
        .toolCall(ToolCall(id: "a", name: "run_command", argumentsJSON: #"{"command":"ls"}"#)),
        .toolCall(ToolCall(id: "b", name: "run_command", argumentsJSON: #"{"command":"pwd"}"#)),
    ])
}

/// Indexed fragments without an id on the continuation still join up.
@Test @MainActor func unindexedContinuationJoinsTheLastCall() {
    let d = StreamDecoder(provider: .google)
    _ = d.events(from: #"data: {"choices":[{"delta":{"tool_calls":[{"id":"a","function":{"name":"run_command","arguments":"{\"command\":"}}]}}]}"#)
    _ = d.events(from: #"data: {"choices":[{"delta":{"tool_calls":[{"function":{"arguments":"\"ls\"}"}}]}}]}"#)
    #expect(d.finish() == [
        .toolCall(ToolCall(id: "a", name: "run_command", argumentsJSON: #"{"command":"ls"}"#)),
    ])
}
