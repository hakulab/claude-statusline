# ==================================================================================================
# Local ccusage Cost Provider
# ==================================================================================================

use ./common.nu [parse-json-record]

const DAILY_FIELDS = [
  "date"
  "has_daily"
  "daily_cost"
]

const BLOCK_FIELDS = [
  "date"
  "has_daily"
  "daily_cost"
  "has_block"
  "block_cost"
  "remaining_minutes"
  "burn_rate"
]

export const CCUSAGE_SPEC = {
  cache_name: "statusline-usage.json"
  lock_name: "statusline-usage.lock"
  refresh: "ccusage:claude"
  fields: $BLOCK_FIELDS
}

export const DAILY_SPEC = {
  cache_name: "statusline-daily.json"
  lock_name: "statusline-daily.lock"
  refresh: "ccusage-daily:claude"
  fields: $DAILY_FIELDS
}

export def ccusage-spec [subcommand: string = "claude", --with-blocks]: nothing -> record {
  if $subcommand == "claude" {
    return (if $with_blocks { $CCUSAGE_SPEC } else { $DAILY_SPEC })
  }
  let suffix = if $with_blocks { "usage" } else { "daily" }
  let refresh_prefix = if $with_blocks { "ccusage" } else { "ccusage-daily" }
  {
    cache_name: $"statusline-ccusage-($subcommand)-($suffix).json"
    lock_name: $"statusline-ccusage-($subcommand)-($suffix).lock"
    refresh: $"($refresh_prefix):($subcommand)"
    fields: (if $with_blocks { $BLOCK_FIELDS } else { $DAILY_FIELDS })
  }
}

export def ccusage-json [
  args: list<string>
  --subcommand: string = "claude"
]: nothing -> record {
  let result = (
    ^ccusage $subcommand ...$args
      --json
      --offline
    | complete
  )
  if $result.exit_code != 0 {
    error make {msg: $"ccusage ($subcommand) ($args | str join ' ') exited ($result.exit_code)"}
  }
  parse-json-record $result.stdout $"ccusage ($subcommand) ($args | str join ' ')"
}

export def current-ccusage [--subcommand: string = "claude", --with-blocks]: nothing -> record {
  let today = (date now | format date "%Y%m%d")
  let block_fields = if $with_blocks {
    let blocks = (ccusage-json ["blocks" "--active"] --subcommand $subcommand)
    let active = (
      $blocks.blocks?
      | default []
      | where ($it.isActive? | default false)
      | get -o 0
    )
    {
      has_block: ($active != null)
      block_cost: ($active.costUSD? | default 0 | into float)
      remaining_minutes: ($active.projection?.remainingMinutes? | default 0 | math floor)
      burn_rate: ($active.burnRate?.costPerHour? | default 0 | into float)
    }
  } else {
    {}
  }
  let daily = (
    ccusage-json [
      "daily"
      "--since" $today
      "--until" $today
    ] --subcommand $subcommand
  )
  let daily_cost = $daily.totals?.totalCost?

  (
    {
      date: $today
      has_daily: ($daily_cost != null)
      daily_cost: ($daily_cost | default 0 | into float)
    }
    | merge $block_fields
  )
}
