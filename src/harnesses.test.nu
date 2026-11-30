#!/usr/bin/env nu

# ==================================================================================================
# Agent Harness Registry and Normalization Tests
# ==================================================================================================

use std/assert
use ./harnesses.nu [normalize-input resolve-harness should-show-block]

# --------------------------------------------------------------------------------------------------
# Harness Resolution
# --------------------------------------------------------------------------------------------------

def "test resolve-harness auto-detects claude and agy payloads" [] {
  assert equal (resolve-harness "auto" {}).id "claude"
  assert equal (resolve-harness "" {model: {id: "claude-opus-4-6"}}).id "claude"

  let agy_cases = [
    {
      name: "plan_tier key"
      input: {plan_tier: "pro"}
    }
    {
      name: "agent_state key"
      input: {agent_state: "idle"}
    }
    {
      name: "conversation_id key"
      input: {conversation_id: "conversation-123"}
    }
    {
      name: "cost.total_usd field"
      input: {cost: {total_usd: 1.5}}
    }
  ]
  for case in $agy_cases {
    let resolved = (resolve-harness "auto" $case.input)
    assert equal $resolved.id "agy" $case.name
    assert equal $resolved.ccusage_subcommand "antigravity" $case.name
    assert equal $resolved.supports_blocks false $case.name
  }
}

def "test resolve-harness handles explicit ids, aliases, and unknown values" [] {
  assert equal (resolve-harness "claude" {plan_tier: "pro"}).id "claude"
  assert equal (resolve-harness "agy" {}).id "agy"
  assert equal (resolve-harness "antigravity" {}).id "agy"
  assert equal (resolve-harness "  Antigravity  " {}).id "agy"

  let err = try {
    resolve-harness "unknown-agent" {}
    ""
  } catch {|e|
    $e.msg
  }
  assert ($err | str contains "unknown agent harness: unknown-agent")
}

# --------------------------------------------------------------------------------------------------
# Input Normalization
# --------------------------------------------------------------------------------------------------

def "test normalize-input maps agy total-usd without clobbering total-cost-usd" [] {
  let agy = (resolve-harness "agy" {})
  let claude = (resolve-harness "claude" {})

  let mapped = (normalize-input $agy {cost: {total_usd: 2.34}})
  assert equal $mapped {
    cost: {
      total_usd: 2.34
      total_cost_usd: 2.34
    }
  }

  let preserved = (
    normalize-input $agy {
      cost: {
        total_usd: 2.34
        total_cost_usd: 9.99
      }
    }
  )
  assert equal $preserved.cost.total_cost_usd 9.99

  let untouched = (normalize-input $claude {cost: {total_usd: 2.34}})
  assert equal $untouched {cost: {total_usd: 2.34}}
}

# --------------------------------------------------------------------------------------------------
# Block Visibility
# --------------------------------------------------------------------------------------------------

def "test should-show-block hides block for harnesses without block support" [] {
  let agy = (resolve-harness "agy" {})
  assert equal (should-show-block $agy {}) false
}

def "test should-show-block keeps block visible for Claude subscription environments" [] {
  let claude = (resolve-harness "claude" {})
  let cases = [
    {
      name: "empty environment"
      env: {}
    }
    {
      name: "unrelated environment variable"
      env: {HOME: "/tmp"}
    }
    {
      name: "empty and whitespace-only Claude variables"
      env: {
        ANTHROPIC_API_KEY: "   "
        ANTHROPIC_AUTH_TOKEN: ""
        ANTHROPIC_BASE_URL: "  "
        CLAUDE_CODE_USE_BEDROCK: ""
        CLAUDE_CODE_USE_VERTEX: "   "
        CLAUDE_CODE_USE_FOUNDRY: ""
      }
    }
    {
      name: "official Anthropic base URL"
      env: {ANTHROPIC_BASE_URL: "https://api.anthropic.com"}
    }
    {
      name: "official base URL with trailing slash"
      env: {ANTHROPIC_BASE_URL: "https://api.anthropic.com/"}
    }
    {
      name: "official base URL with multiple trailing slashes"
      env: {ANTHROPIC_BASE_URL: "https://api.anthropic.com///"}
    }
    {
      name: "official base URL uppercase with trailing slash"
      env: {ANTHROPIC_BASE_URL: "HTTPS://API.ANTHROPIC.COM/"}
    }
    {
      name: "official base URL with surrounding whitespace"
      env: {ANTHROPIC_BASE_URL: "  https://api.anthropic.com/  "}
    }
    {
      name: "falsy cloud flag 0"
      env: {CLAUDE_CODE_USE_BEDROCK: "0"}
    }
    {
      name: "falsy cloud flag false"
      env: {CLAUDE_CODE_USE_VERTEX: "false"}
    }
    {
      name: "falsy cloud flag FALSE"
      env: {CLAUDE_CODE_USE_FOUNDRY: "FALSE"}
    }
    {
      name: "falsy cloud flag no"
      env: {CLAUDE_CODE_USE_BEDROCK: "no"}
    }
    {
      name: "falsy cloud flag off"
      env: {CLAUDE_CODE_USE_VERTEX: "off"}
    }
    {
      name: "falsy cloud flag disabled"
      env: {CLAUDE_CODE_USE_FOUNDRY: "disabled"}
    }
    {
      name: "falsy cloud flag integer 0"
      env: {CLAUDE_CODE_USE_BEDROCK: 0}
    }
    {
      name: "falsy cloud flag bool false"
      env: {CLAUDE_CODE_USE_VERTEX: false}
    }
  ]
  for case in $cases {
    assert equal (should-show-block $claude $case.env) true $case.name
  }
}

def "test should-show-block hides block for Claude non-subscription environments" [] {
  let claude = (resolve-harness "claude" {})
  let cases = [
    {
      name: "ANTHROPIC_API_KEY set"
      env: {ANTHROPIC_API_KEY: "sk-ant-test"}
    }
    {
      name: "ANTHROPIC_API_KEY set to 0"
      env: {ANTHROPIC_API_KEY: "0"}
    }
    {
      name: "ANTHROPIC_AUTH_TOKEN set"
      env: {ANTHROPIC_AUTH_TOKEN: "tok-test"}
    }
    {
      name: "custom base URL"
      env: {ANTHROPIC_BASE_URL: "https://proxy.example.com"}
    }
    {
      name: "custom base URL with path"
      env: {ANTHROPIC_BASE_URL: "https://proxy.example.com/anthropic"}
    }
    {
      name: "non-HTTPS Anthropic base URL"
      env: {ANTHROPIC_BASE_URL: "http://api.anthropic.com"}
    }
    {
      name: "Anthropic base URL with custom path"
      env: {ANTHROPIC_BASE_URL: "https://api.anthropic.com/proxy"}
    }
    {
      name: "lookalike Anthropic base URL host"
      env: {ANTHROPIC_BASE_URL: "https://api.anthropic.com.evil.test"}
    }
    {
      name: "official base URL combined with API key"
      env: {
        ANTHROPIC_BASE_URL: "https://api.anthropic.com"
        ANTHROPIC_API_KEY: "sk-ant-test"
      }
    }
    {
      name: "Bedrock flag 1"
      env: {CLAUDE_CODE_USE_BEDROCK: "1"}
    }
    {
      name: "Vertex flag true"
      env: {CLAUDE_CODE_USE_VERTEX: "true"}
    }
    {
      name: "Foundry flag TRUE"
      env: {CLAUDE_CODE_USE_FOUNDRY: "TRUE"}
    }
    {
      name: "Bedrock flag yes"
      env: {CLAUDE_CODE_USE_BEDROCK: "yes"}
    }
    {
      name: "Vertex flag YES"
      env: {CLAUDE_CODE_USE_VERTEX: "YES"}
    }
    {
      name: "Foundry flag on"
      env: {CLAUDE_CODE_USE_FOUNDRY: "on"}
    }
    {
      name: "Bedrock flag ON"
      env: {CLAUDE_CODE_USE_BEDROCK: "ON"}
    }
    {
      name: "Vertex flag padded 1"
      env: {CLAUDE_CODE_USE_VERTEX: " 1 "}
    }
    {
      name: "Foundry flag integer 1"
      env: {CLAUDE_CODE_USE_FOUNDRY: 1}
    }
    {
      name: "Bedrock flag bool true"
      env: {CLAUDE_CODE_USE_BEDROCK: true}
    }
  ]
  for case in $cases {
    assert equal (should-show-block $claude $case.env) false $case.name
  }
}
