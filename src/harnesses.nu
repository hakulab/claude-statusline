# ==================================================================================================
# Agent Harness Registry and Normalization
# ==================================================================================================

const HARNESSES = [
  {
    id: "claude"
    aliases: ["claude"]
    ccusage_subcommand: "claude"
    supports_blocks: true
  }
  {
    id: "agy"
    aliases: ["agy" "antigravity"]
    ccusage_subcommand: "antigravity"
    supports_blocks: false
  }
]

# --------------------------------------------------------------------------------------------------
# Claude Code Harness
# --------------------------------------------------------------------------------------------------

const OFFICIAL_ANTHROPIC_BASE_URL = "https://api.anthropic.com"

const NON_SUBSCRIPTION_ENV_KEYS = [
  "ANTHROPIC_API_KEY"
  "ANTHROPIC_AUTH_TOKEN"
]

const CLOUD_PROVIDER_ENV_KEYS = [
  "CLAUDE_CODE_USE_BEDROCK"
  "CLAUDE_CODE_USE_VERTEX"
  "CLAUDE_CODE_USE_FOUNDRY"
]

const TRUTHY_ENV_VALUES = [
  "1"
  "true"
  "yes"
  "on"
]

def env-string [env_vars: record, key: string]: nothing -> string {
  $env_vars | get -o $key | default "" | into string | str trim
}

def env-truthy [env_vars: record, key: string]: nothing -> bool {
  (env-string $env_vars $key | str lowercase) in $TRUTHY_ENV_VALUES
}

def has-custom-base-url [env_vars: record]: nothing -> bool {
  let raw = (env-string $env_vars "ANTHROPIC_BASE_URL")
  if ($raw | is-empty) {
    return false
  }
  ($raw | str trim --right --char "/" | str lowercase) != $OFFICIAL_ANTHROPIC_BASE_URL
}

def claude-should-show-block [env_vars: record]: nothing -> bool {
  let has_api_auth = (
    $NON_SUBSCRIPTION_ENV_KEYS | any {|key| env-string $env_vars $key | is-not-empty }
  )
  let has_cloud_provider = (
    $CLOUD_PROVIDER_ENV_KEYS | any {|key| env-truthy $env_vars $key }
  )
  not ($has_api_auth or $has_cloud_provider or (has-custom-base-url $env_vars))
}

# --------------------------------------------------------------------------------------------------
# Antigravity Harness
# --------------------------------------------------------------------------------------------------

def is-agy-input [input: record]: nothing -> bool {
  (
    ("plan_tier" in $input)
    or ("agent_state" in $input)
    or ("conversation_id" in $input)
    or ($input.cost?.total_usd? != null)
  )
}

def normalize-agy-input [input: record]: nothing -> record {
  if ($input.cost?.total_cost_usd? == null) and ($input.cost?.total_usd? != null) {
    $input | upsert cost ($input.cost | upsert total_cost_usd $input.cost.total_usd)
  } else {
    $input
  }
}

# --------------------------------------------------------------------------------------------------
# Harness Resolution and Dispatch
# --------------------------------------------------------------------------------------------------

def harness-by-id [id: string]: nothing -> record {
  $HARNESSES | where id == $id | first
}

export def known-ccusage-subcommands []: nothing -> list<string> {
  $HARNESSES | get ccusage_subcommand | uniq
}

export def resolve-harness [agent_flag: string, input: record]: nothing -> record {
  let normalized = ($agent_flag | str trim | str lowercase)
  if ($normalized | is-empty) or ($normalized == "auto") {
    if (is-agy-input $input) {
      return (harness-by-id "agy")
    }
    return (harness-by-id "claude")
  }

  let found = ($HARNESSES | where {|h| $normalized in $h.aliases } | get -o 0)
  if $found == null {
    let known = ($HARNESSES | get id | str join ", ")
    error make {msg: $"unknown agent harness: ($agent_flag) \(expected auto, ($known)\)"}
  }
  $found
}

export def normalize-input [harness: record, input: record]: nothing -> record {
  match $harness.id {
    "agy" => { normalize-agy-input $input }
    _ => $input
  }
}

export def should-show-block [harness: record, env_vars: record]: nothing -> bool {
  if not $harness.supports_blocks {
    return false
  }
  match $harness.id {
    "claude" => { claude-should-show-block $env_vars }
    _ => true
  }
}
