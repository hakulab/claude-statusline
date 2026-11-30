#!/usr/bin/env nu

# ==================================================================================================
# Local ccusage Cost Provider Tests
# ==================================================================================================

use std/assert
use ./ccusage.nu [CCUSAGE_SPEC DAILY_SPEC ccusage-json ccusage-spec current-ccusage]
use ./providers.testlib.nu [install-stub read-calls]

const CCUSAGE_STUB = path self "../ccusage.stub.nu"

def "test ccusage-spec keeps claude filenames and isolates other subcommands" [] {
  assert equal (ccusage-spec "claude" --with-blocks) $CCUSAGE_SPEC
  assert equal (ccusage-spec "claude") $DAILY_SPEC

  let agy_daily = (ccusage-spec "antigravity")
  assert equal $agy_daily.cache_name "statusline-ccusage-antigravity-daily.json"
  assert equal $agy_daily.lock_name "statusline-ccusage-antigravity-daily.lock"
  assert equal $agy_daily.refresh "ccusage-daily:antigravity"
  assert equal $agy_daily.fields $DAILY_SPEC.fields

  let agy_blocks = (ccusage-spec "antigravity" --with-blocks)
  assert equal $agy_blocks.cache_name "statusline-ccusage-antigravity-usage.json"
  assert equal $agy_blocks.lock_name "statusline-ccusage-antigravity-usage.lock"
  assert equal $agy_blocks.refresh "ccusage:antigravity"
  assert equal $agy_blocks.fields $CCUSAGE_SPEC.fields
}

def "test ccusage-json reports nonzero exit and scalar JSON errors" [] {
  let dir = (mktemp --directory)
  install-stub $CCUSAGE_STUB $dir "ccusage"
  let log = ($dir | path join "ccusage.jsonl")

  let exit_err = with-env {
    CCUSAGE_MODE: "fail-blocks"
    PATH: ($env.PATH | prepend $dir)
    STUB_LOG: $log
  } {
    try {
      ccusage-json ["blocks" "--active"]
      ""
    } catch {|e|
      $e.msg
    }
  }
  assert equal $exit_err "ccusage claude blocks --active exited 1"

  let scalar_err = with-env {
    CCUSAGE_MODE: "scalar-blocks"
    PATH: ($env.PATH | prepend $dir)
    STUB_LOG: $log
  } {
    try {
      ccusage-json ["blocks" "--active"]
      ""
    } catch {|e|
      $e.msg
    }
  }
  assert equal $scalar_err "ccusage claude blocks --active returned invalid JSON"
}

def "test current-ccusage fetches daily only by default and supports subcommands" [] {
  let dir = (mktemp --directory)
  install-stub $CCUSAGE_STUB $dir "ccusage"
  let log = ($dir | path join "ccusage.jsonl")
  let today = (date now | format date "%Y%m%d")

  let daily = with-env {
    CCUSAGE_MODE: "success"
    PATH: ($env.PATH | prepend $dir)
    STUB_LOG: $log
  } {
    current-ccusage
  }
  assert equal $daily {
    date: $today
    has_daily: true
    daily_cost: 40.75
  }
  assert equal (read-calls $log | length) 1

  let full_log = ($dir | path join "ccusage-full.jsonl")
  let full = with-env {
    CCUSAGE_MODE: "success"
    PATH: ($env.PATH | prepend $dir)
    STUB_LOG: $full_log
  } {
    current-ccusage --with-blocks
  }
  assert equal $full {
    date: $today
    has_daily: true
    daily_cost: 40.75
    has_block: true
    block_cost: 12.5
    remaining_minutes: 185
    burn_rate: 3.25
  }
  assert equal (read-calls $full_log | length) 2

  let agy_log = ($dir | path join "ccusage-agy.jsonl")
  let agy_daily = with-env {
    CCUSAGE_MODE: "success"
    PATH: ($env.PATH | prepend $dir)
    STUB_LOG: $agy_log
  } {
    current-ccusage --subcommand "antigravity"
  }
  assert equal $agy_daily {
    date: $today
    has_daily: true
    daily_cost: 15.25
  }
  let agy_calls = (read-calls $agy_log)
  assert equal ($agy_calls | length) 1
  assert equal $agy_calls.0.args.0 "antigravity"
}
