#!/usr/bin/env swift
// Check the JSON key conversion the app's decoder does.
//
// The gateway writes `actual_cost_usd` and `estimated_cost_usd`; the models
// spell them `actualCostUSD` / `estimatedCostUSD`. A conversion that only
// camel-cases the key lands on `actualCostUsd`, which never matches — the
// spend stays 0 and the cost readout never shows.
//
//     swift scripts/probe-property-keys.swift
//
// The function below mirrors `HermesCoding.propertyKey`
// (HermesIOS/Core/Models/HermesModels.swift) — keep the two in step.

let initialisms: Set<String> = ["Id", "Usd"]

func propertyKey(for raw: String) -> String {
    let parts = raw.split(separator: "_", omittingEmptySubsequences: false)
    guard parts.count > 1 else { return raw }
    var key = String(parts[0])
    for part in parts.dropFirst() where !part.isEmpty {
        if initialisms.contains(part.prefix(1).uppercased() + part.dropFirst().lowercased()) {
            key += part.uppercased()
        } else {
            key += part.prefix(1).uppercased() + part.dropFirst()
        }
    }
    return key
}

var failures = 0
let cases: [(String, String)] = [
    ("actual_cost_usd", "actualCostUSD"),
    ("estimated_cost_usd", "estimatedCostUSD"),
    ("tool_call_id", "toolCallID"),
    ("cron_execution_id", "cronExecutionID"),
    ("project_id", "projectID"),
    ("parent_session_id", "parentSessionID"),
    ("connection_id", "connectionID"),
    ("last_active", "lastActive"),
    ("input_tokens", "inputTokens"),
    ("git_branch", "gitBranch"),
    ("git_repo_root", "gitRepoRoot"),
    ("handoff_platform", "handoffPlatform"),
    ("display_name", "displayName"),
    ("message_count", "messageCount"),
    ("tool_call_count", "toolCallCount"),
    ("is_active", "isActive"),
    ("is_default_profile", "isDefaultProfile"),
    ("scheduler_owned", "schedulerOwned"),
]
for (raw, expected) in cases {
    let got = propertyKey(for: raw)
    if got != expected {
        print("FAIL", raw, got, expected)
        failures += 1
    }
}
print("failures:", failures)