import Foundation

var failures = 0

func check(_ actual: String, _ expected: String, _ what: String) {
    if actual != expected {
        failures += 1
        print("FAIL " + what + ": got [" + actual + "] want [" + expected + "]")
    }
}

// Every expectation below is traced by hand through the desktop's rules
// (apps/desktop/src/lib/model-status-label.ts).
let cases: [(model: String, name: String, tag: String)] = [
    ("anthropic/claude-opus-4.6", "Opus 4.6", ""),
    ("claude-haiku-4-5", "Haiku 4.5", ""),
    ("claude-sonnet-5[1m]", "Sonnet 5", "1M"),
    ("gpt-5.1-codex", "GPT-5.1-codex", ""),
    ("openai/gpt-4o", "GPT-4o", ""),
    ("gemini-2.5-pro", "Gemini 2.5 Pro", ""),
    ("deepseek-v4.1-flash", "DeepSeek V4.1", "Flash"),
    ("glm-5.2", "GLM 5.2", ""),
    ("minimax-m2", "MiniMax M2", ""),
    ("xai/grok-4-fast", "Grok 4", "Fast"),
    ("llama-3.1-70b-instruct-q4_k_m", "Llama 3.1 70B", "Q4"),
    ("qwen3-235b-a22b", "Qwen3 235B A22B", ""),
    ("no-slash-model", "No Slash Model", ""),
]
for testCase in cases {
    let parts = ModelDisplay.displayParts(testCase.model)
    check(parts.name, testCase.name, "name of " + testCase.model)
    check(parts.tag, testCase.tag, "tag of " + testCase.model)
    let combined = testCase.tag.isEmpty ? testCase.name : testCase.name + " " + testCase.tag
    check(ModelDisplay.displayName(testCase.model), combined, "displayName of " + testCase.model)
}

// A variant and a quant in either order are the same model.
let orderA = ModelDisplay.displayParts("model-x-flash-q8_0")
let orderB = ModelDisplay.displayParts("model-x-q8_0-flash")
check(orderA.name, orderB.name, "variant/quant order: name")
check(orderA.tag, orderB.tag, "variant/quant order: tag")
check(orderA.tag, "Flash Q8", "variant/quant tag content")

check(ModelDisplay.baseId("anthropic/claude-opus-4.6"), "claude-opus-4.6", "baseId strips prefix")
check(ModelDisplay.baseId("no-slash"), "no-slash", "baseId keeps whole id")
check(ModelDisplay.providerDisplayName("openai-codex"), "ChatGPT or Codex Subscription", "provider map")
check(ModelDisplay.providerDisplayName("xai-oauth"), "xAI Grok", "provider map oauth")
check(ModelDisplay.providerDisplayName(" weird-Provider "), "weird-Provider", "provider fallback trims")
check(ModelDisplay.effortLabel("xhigh"), "極高", "effort label")
check(ModelDisplay.effortLabel("none"), "關閉", "effort label none")
check(ModelDisplay.effortLabel("bogus"), "bogus", "eff effort label passthrough")

print("probe-model-display: " + (failures == 0 ? "0 failures" : String(failures) + " failures"))
exit(failures == 0 ? 0 : 1)
