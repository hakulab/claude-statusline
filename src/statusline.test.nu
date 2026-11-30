#!/usr/bin/env nu

# ==================================================================================================
# Multi-Agent Status Line Integration Tests
# ==================================================================================================

use std/assert
use std-rfc/str
use ./harnesses.nu [resolve-harness should-show-block]
use ./providers/ccusage.nu [CCUSAGE_SPEC DAILY_SPEC ccusage-spec]

const SCRIPT_DIR = path self "."
const SCRIPT = ($SCRIPT_DIR | path join "statusline.nu")

const API_BASE_URL = "https://api.example.com"
const BILLING_URL = "https://billing.example.com/v1/usage"
const BILLING_SPEC = {
  cache_name: "statusline-source-billing.json"
  lock_name: "statusline-source-billing.lock"
  refresh: "source:billing"
  fields: [
    "date"
    "has_cost"
    "daily_cost"
  ]
}

# --------------------------------------------------------------------------------------------------
# Fixtures and Helpers
# --------------------------------------------------------------------------------------------------

def utc-today []: nothing -> string {
  date now | date to-timezone "UTC" | format date "%Y%m%d"
}

def cached-usage [today: string]: nothing -> record {
  {
    date: $today
    has_daily: true
    daily_cost: 8.25
    has_block: true
    block_cost: 4.5
    remaining_minutes: 125
    burn_rate: 1.75
  }
}

def refreshed-usage [today: string]: nothing -> record {
  {
    date: $today
    has_daily: true
    daily_cost: 40.75
    has_block: true
    block_cost: 12.5
    remaining_minutes: 185
    burn_rate: 3.25
  }
}

def refreshed-daily [today: string]: nothing -> record {
  {
    date: $today
    has_daily: true
    daily_cost: 40.75
  }
}

def refreshed-remote [today: string]: nothing -> record {
  {
    date: $today
    has_cost: true
    daily_cost: 198.11
  }
}

def expected-flock-call [
  cache_dir: path
  config: path
  lock_name: string
  target: string
]: nothing -> record {
  {
    lock: ($cache_dir | path join $lock_name)
    command: [
      $nu.current-exe
      "--no-config-file"
      $SCRIPT
      "--config" $config
      "--cache-dir" $cache_dir
      "--refresh" $target
    ]
  }
}

def blocks-call []: nothing -> record {
  {
    args: [
      "claude"
      "blocks"
      "--active"
      "--json"
      "--offline"
    ]
    lock_exists: true
  }
}

def daily-call [today: string]: nothing -> record {
  {
    args: [
      "claude"
      "daily"
      "--since" $today
      "--until" $today
      "--json"
      "--offline"
    ]
    lock_exists: true
  }
}

def refresh-calls [today: string]: nothing -> list<record> {
  [
    (blocks-call)
    (daily-call $today)
  ]
}

def read-calls [log: path]: nothing -> list<record> {
  if ($log | path exists) {
    open $log | from json --objects
  } else {
    []
  }
}

def statusline-fields [output: string]: nothing -> record {
  let columns = (
    $output
    | ansi strip
    | lines
    | get -o 1
    | default ""
    | split row " | "
  )
  {
    block: ($columns | where ($it | str starts-with "Block:") | first | default "")
    daily: ($columns | where ($it | str starts-with "Today:") | first | default "")
  }
}

def invoke-statusline [
  dir: path
  --ccusage-mode: string = "success"
  --curl-mode: string = "success"
  --base-url: string = ""
  --no-token
  --no-ca
  --no-color: string = ""
  --tz: string = "UTC"
  --fail-mv
  --lock-held
  --async
  --extra-config: record = {}
  --extra-env: record = {}
  --extra-input: record = {}
  --extra-path: string = ""
]: nothing -> record {
  let cache_dir = ($dir | path join "cache")
  mkdir $cache_dir
  let ccusage_lock = ($cache_dir | path join $CCUSAGE_SPEC.lock_name)
  let daily_lock = ($cache_dir | path join $DAILY_SPEC.lock_name)
  let remote_lock = ($cache_dir | path join $BILLING_SPEC.lock_name)
  let ccusage_log = ($dir | path join "ccusage-calls.jsonl")
  let curl_log = ($dir | path join "curl-calls.jsonl")
  let flock_log = ($dir | path join "flock-calls.jsonl")
  let config = ($dir | path join "config.toml")
  let cwd = ($dir | path join "work")
  mkdir $cwd

  let token_file = ($dir | path join "billing-token")
  if not $no_token {
    "test-billing-token" | save --force --raw $token_file
  }
  let ca_file = ($dir | path join "ca-bundle.crt")
  if not $no_ca {
    "dummy-ca" | save --force --raw $ca_file
  }

  let base_cfg = {
    defaults: {
      cache_ttl: "60s"
      max_stale: "15m"
      timeout: "5s"
    }
    local: {
      provider: "ccusage"
    }
    models: {
      "claude-opus-5-5": "Opus 5.5"
    }
    cost_sources: [
      {
        id: "billing"
        match: {
          env_prefix: {
            ANTHROPIC_BASE_URL: $API_BASE_URL
          }
        }
        source: {
          type: "http"
          url: $BILLING_URL
          query: {
            start: "{start_utc}"
            end: "{end_utc}"
            scope: "user"
          }
          auth: {
            type: "bearer_file"
            path: $token_file
          }
          ca_file: $ca_file
          no_proxy: true
          extract: ["usage" "total_usd"]
        }
      }
    ]
  }
  let merged_cfg = ($base_cfg | merge $extra_config)
  ($merged_cfg | to toml | save --force --raw $config)

  let claude_env = (
    {
      ANTHROPIC_API_KEY: ""
      ANTHROPIC_AUTH_TOKEN: ""
      ANTHROPIC_BASE_URL: $base_url
      CLAUDE_CODE_USE_BEDROCK: ""
      CLAUDE_CODE_USE_FOUNDRY: ""
      CLAUDE_CODE_USE_VERTEX: ""
      NO_COLOR: $no_color
    }
    | merge $extra_env
  )
  let has_block_segment = (
    "block" in ($merged_cfg.layout?.rows? | default [["block"]] | flatten)
  )
  let claude_harness = (resolve-harness "claude" {})
  let expected_ccusage_lock = (
    if $has_block_segment and (should-show-block $claude_harness $claude_env) {
      $ccusage_lock
    } else {
      $daily_lock
    }
  )
  let sync_args = if $async { [] } else { ["--sync-refresh"] }
  let path_list = if ($extra_path | is-not-empty) {
    $env.PATH | prepend $env.NU_TEST_STUBS | prepend $extra_path
  } else {
    $env.PATH | prepend $env.NU_TEST_STUBS
  }

  let payload = (
    {
      workspace: {current_dir: $cwd}
      cost: {total_cost_usd: 1.23}
    }
    | merge $extra_input
  )

  let run_env = (
    $claude_env
    | merge {
      CCUSAGE_MODE: $ccusage_mode
      CURL_LOG: $curl_log
      CURL_MODE: $curl_mode
      FLOCK_LOG: $flock_log
      PATH: $path_list
      STUB_FLOCK_HELD: (if $lock_held { "1" } else { "0" })
      STUB_LOCK: $expected_ccusage_lock
      STUB_LOG: $ccusage_log
      STUB_MV_FAIL: (if $fail_mv { "1" } else { "0" })
      STUB_REMOTE_LOCK: $remote_lock
      TZ: $tz
    }
  )
  let run = with-env $run_env {
    (
      $payload
      | to json
      | ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --config $config
          --cache-dir $cache_dir
          ...$sync_args
      | complete
    )
  }

  {
    cache_dir: $cache_dir
    ccusage_cache: ($cache_dir | path join $CCUSAGE_SPEC.cache_name)
    daily_cache: ($cache_dir | path join $DAILY_SPEC.cache_name)
    remote_cache: ($cache_dir | path join $BILLING_SPEC.cache_name)
    ccusage_lock: $ccusage_lock
    daily_lock: $daily_lock
    remote_lock: $remote_lock
    config: $config
    token_file: $token_file
    ca_file: $ca_file
    run: $run
    calls: (read-calls $ccusage_log)
    curl_calls: (read-calls $curl_log)
    flock_calls: (read-calls $flock_log)
    fields: (statusline-fields $run.stdout)
    lines: ($run.stdout | ansi strip | lines)
    temporary_files: (ls $cache_dir | where ($it.name | str ends-with ".tmp") | get name)
  }
}

def assert-stale-preserved [result: record, original: string] {
  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.flock_calls [
    (
      expected-flock-call
        $result.cache_dir
        $result.config
        $CCUSAGE_SPEC.lock_name
        $CCUSAGE_SPEC.refresh
    )
  ]
  assert equal $result.fields {
    block: "Block: $4.50 (2h5m left, $1.75/h)"
    daily: "Today: $8.25"
  }
  assert equal (open --raw $result.ccusage_cache) $original
  assert equal $result.temporary_files []
  assert ($result.ccusage_lock | path exists)
}

# --------------------------------------------------------------------------------------------------
# Input Handling
# --------------------------------------------------------------------------------------------------

def "test empty or minimal stdin renders cleanly without error" [] {
  let dir = (mktemp --directory)
  let config = ($dir | path join "config.toml")
  (
    {
      layout: {
        rows: [
          ["dir" "git"]
          ["context" "time"]
        ]
      }
    }
    | to toml
    | save --force --raw $config
  )

  for raw in ["" "{}" "not-json"] {
    let run = (
      $raw
      | ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --config $config
          --cache-dir ($dir | path join "cache")
      | complete
    )
    assert equal $run.exit_code 0 $run.stderr
    assert ($run.stdout | ansi strip | str contains "Ctx: 0%")
  }
}

# --------------------------------------------------------------------------------------------------
# Default Layout and Caching
# --------------------------------------------------------------------------------------------------

def "test fresh cache skips flock, ccusage, and curl and omits Sess" [] {
  let dir = (mktemp --directory)
  let today = (utc-today)
  let cache_dir = ($dir | path join "cache")
  mkdir $cache_dir
  (cached-usage $today) | save ($cache_dir | path join $CCUSAGE_SPEC.cache_name)

  let result = (invoke-statusline $dir)
  assert equal $result.run.exit_code 0 $result.run.stderr

  assert equal $result.flock_calls []
  assert equal $result.calls []
  assert equal $result.curl_calls []
  assert not ($result.lines.1 | str contains "Sess:")
  assert equal $result.fields {
    block: "Block: $4.50 (2h5m left, $1.75/h)"
    daily: "Today: $8.25"
  }
}

def "test stale cache serves stale immediately and refreshes cache for next render" [] {
  let dir = (mktemp --directory)
  let today = (utc-today)
  let cache_dir = ($dir | path join "cache")
  mkdir $cache_dir
  let cache = ($cache_dir | path join $CCUSAGE_SPEC.cache_name)
  (cached-usage $today) | save $cache
  touch -d "5 minutes ago" $cache

  let first = (invoke-statusline $dir)
  assert equal $first.run.exit_code 0 $first.run.stderr
  assert equal $first.flock_calls [
    (
      expected-flock-call
        $first.cache_dir
        $first.config
        $CCUSAGE_SPEC.lock_name
        $CCUSAGE_SPEC.refresh
    )
  ]
  assert equal $first.calls (refresh-calls $today)
  assert equal $first.curl_calls []
  assert equal $first.fields {
    block: "Block: $4.50 (2h5m left, $1.75/h)"
    daily: "Today: $8.25"
  }
  assert equal (open $first.ccusage_cache) (refreshed-usage $today)
  assert ($first.ccusage_lock | path exists)

  let second = (invoke-statusline $dir)
  assert equal $second.run.exit_code 0 $second.run.stderr
  assert equal $second.fields {
    block: "Block: $12.50 (3h5m left, $3.25/h)"
    daily: "Today: $40.75"
  }
}

def "test query and publication failures preserve stale cache without temporary files" [] {
  let today = (utc-today)
  for case in [
    {
      mode: "fail-blocks"
      fail_mv: false
      expected_calls: [(blocks-call)]
    }
    {
      mode: "fail-daily"
      fail_mv: false
      expected_calls: (refresh-calls $today)
    }
    {
      mode: "success"
      fail_mv: true
      expected_calls: (refresh-calls $today)
    }
  ] {
    let dir = (mktemp --directory)
    let cache_dir = ($dir | path join "cache")
    mkdir $cache_dir
    let cache = ($cache_dir | path join $CCUSAGE_SPEC.cache_name)
    (cached-usage $today) | save $cache
    let original = (open --raw $cache)
    touch -d "5 minutes ago" $cache

    let result = (invoke-statusline $dir --ccusage-mode $case.mode --fail-mv=$case.fail_mv)
    assert-stale-preserved $result $original
    assert equal $result.calls $case.expected_calls
  }
}

def "test held lock respects max-stale bound and renders no usage when uncached" [] {
  let today = (utc-today)
  for case in [
    {
      age: "5 minutes ago"
      expected_block: "Block: $4.50 (2h5m left, $1.75/h)"
      expected_daily: "Today: $8.25"
    }
    {
      age: "16 minutes ago"
      expected_block: ""
      expected_daily: ""
    }
  ] {
    let dir = (mktemp --directory)
    let cache_dir = ($dir | path join "cache")
    mkdir $cache_dir
    let cache = ($cache_dir | path join $CCUSAGE_SPEC.cache_name)
    (cached-usage $today) | save $cache
    touch -d $case.age $cache

    let result = (invoke-statusline $dir --lock-held)
    assert equal $result.run.exit_code 0 $result.run.stderr
    assert equal $result.calls []
    assert equal $result.fields {
      block: $case.expected_block
      daily: $case.expected_daily
    }
  }

  let empty_dir = (mktemp --directory)
  let uncached = (invoke-statusline $empty_dir --lock-held)
  assert equal $uncached.run.exit_code 0 $uncached.run.stderr
  assert equal $uncached.fields {
    block: ""
    daily: ""
  }
}

# --------------------------------------------------------------------------------------------------
# Custom Layout and Optional Segments
# --------------------------------------------------------------------------------------------------

def "test custom layout renders mode, session, custom separator, and per-row separators" [] {
  let dir = (mktemp --directory)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir" "mode"]
        ["model" "session" "context"]
      ]
      separator: " · "
      separators: [" / "]
    }
  }
  let extra_in = {
    model: {
      id: "claude-opus-5-5[1m]"
      display_name: "claude-opus-5-5[1m]"
    }
    context_window: {
      context_window_size: 1000000
      current_usage: {
        input_tokens: 420000
      }
    }
    effort: {
      level: "high"
    }
    vim: {
      mode: "NORMAL"
    }
  }

  let result = (invoke-statusline $dir --extra-config $extra_cfg --extra-input $extra_in)
  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.lines [
    "work / NORMAL"
    "Opus 5.5 (1M) high · Sess: $1.23 · Ctx: 42% (420k/1000k)"
  ]
}

# --------------------------------------------------------------------------------------------------
# Lazy On-Demand Execution
# --------------------------------------------------------------------------------------------------

def "test layout without git skips invoking git binary" [] {
  let dir = (mktemp --directory)
  let spy_bin = ($dir | path join "spy-bin")
  let git_log = ($dir | path join "git-called")
  mkdir $spy_bin
  let git_spy = ($spy_bin | path join "git")
  (
    $"
    #!($nu.current-exe) --no-config-file
    'called' | save --append ($git_log | to nuon)
    "
    | str dedent
  )
  | save --force --raw $git_spy
  ^chmod +x $git_spy

  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["context" "time"]
      ]
    }
  }
  let result = (invoke-statusline $dir --extra-config $extra_cfg --extra-path $spy_bin)
  assert equal $result.run.exit_code 0 $result.run.stderr
  assert not ($git_log | path exists)
}

def "test layout without block skips ccusage blocks and queries daily only" [] {
  let dir = (mktemp --directory)
  let today = (utc-today)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["context" "today"]
      ]
    }
  }
  let first = (invoke-statusline $dir --extra-config $extra_cfg)
  assert equal $first.run.exit_code 0 $first.run.stderr
  assert equal $first.flock_calls [
    (expected-flock-call $first.cache_dir $first.config $DAILY_SPEC.lock_name $DAILY_SPEC.refresh)
  ]
  assert equal $first.calls [(daily-call $today)]

  let second = (invoke-statusline $dir --extra-config $extra_cfg)
  assert equal $second.fields {
    block: ""
    daily: "Today: $40.75"
  }
}

def "test layout without block or today skips ccusage and remote cost providers" [] {
  let dir = (mktemp --directory)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["context" "session" "time"]
      ]
    }
  }
  let result = (
    invoke-statusline $dir
      --base-url $"($API_BASE_URL)/anthropic"
      --extra-config $extra_cfg
  )
  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.flock_calls []
  assert equal $result.calls []
  assert equal $result.curl_calls []
  assert ($result.lines.1 | str contains "Sess: $1.23")
  assert equal $result.fields {
    block: ""
    daily: ""
  }
}

def "test non-subscription env hides block and skips ccusage blocks" [] {
  let today = (utc-today)
  let cases = [
    {
      name: "ANTHROPIC_API_KEY"
      env: {ANTHROPIC_API_KEY: "sk-ant-test"}
    }
    {
      name: "ANTHROPIC_AUTH_TOKEN"
      env: {ANTHROPIC_AUTH_TOKEN: "tok-test"}
    }
    {
      name: "custom ANTHROPIC_BASE_URL"
      env: {ANTHROPIC_BASE_URL: "https://proxy.example.com"}
    }
    {
      name: "CLAUDE_CODE_USE_BEDROCK"
      env: {CLAUDE_CODE_USE_BEDROCK: "1"}
    }
    {
      name: "CLAUDE_CODE_USE_VERTEX"
      env: {CLAUDE_CODE_USE_VERTEX: "true"}
    }
    {
      name: "CLAUDE_CODE_USE_FOUNDRY"
      env: {CLAUDE_CODE_USE_FOUNDRY: "yes"}
    }
  ]
  for case in $cases {
    let dir = (mktemp --directory)
    let first = (invoke-statusline $dir --extra-env $case.env)
    assert equal $first.run.exit_code 0 $"($case.name): ($first.run.stderr)"
    assert equal $first.flock_calls [
      (expected-flock-call $first.cache_dir $first.config $DAILY_SPEC.lock_name $DAILY_SPEC.refresh)
    ] $case.name
    assert equal $first.calls [(daily-call $today)] $case.name

    let second = (invoke-statusline $dir --extra-env $case.env)
    assert equal $second.run.exit_code 0 $"($case.name): ($second.run.stderr)"
    assert equal $second.fields {
      block: ""
      daily: "Today: $40.75"
    } $case.name
  }
}

def "test non-subscription env with block-only layout skips ccusage completely" [] {
  let dir = (mktemp --directory)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["context" "block" "time"]
      ]
    }
  }
  let result = (
    invoke-statusline $dir
      --extra-config $extra_cfg
      --extra-env {ANTHROPIC_API_KEY: "sk-ant-test"}
  )
  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.flock_calls []
  assert equal $result.calls []
  assert equal $result.curl_calls []
  assert equal $result.fields {
    block: ""
    daily: ""
  }
  assert equal ($result.lines.1 | split row " | " | length) 2
}

def "test official base url and falsy cloud flags keep block visible" [] {
  let dir = (mktemp --directory)
  let today = (utc-today)
  let extra_env = {
    CLAUDE_CODE_USE_BEDROCK: "0"
    CLAUDE_CODE_USE_VERTEX: "false"
    CLAUDE_CODE_USE_FOUNDRY: "off"
  }

  let first = (
    invoke-statusline $dir
      --base-url "HTTPS://API.ANTHROPIC.COM/"
      --extra-env $extra_env
  )
  assert equal $first.run.exit_code 0 $first.run.stderr
  assert equal $first.flock_calls [
    (
      expected-flock-call
        $first.cache_dir
        $first.config
        $CCUSAGE_SPEC.lock_name
        $CCUSAGE_SPEC.refresh
    )
  ]
  assert equal $first.calls (refresh-calls $today)

  let second = (
    invoke-statusline $dir
      --base-url "HTTPS://API.ANTHROPIC.COM/"
      --extra-env $extra_env
  )
  assert equal $second.run.exit_code 0 $second.run.stderr
  assert equal $second.fields {
    block: "Block: $12.50 (3h5m left, $3.25/h)"
    daily: "Today: $40.75"
  }
}

# --------------------------------------------------------------------------------------------------
# Remote and Command Cost Sources
# --------------------------------------------------------------------------------------------------

def "test http cost source skips blocks, queries endpoint, and renders combined Today" [] {
  let dir = (mktemp --directory)
  let today = (utc-today)
  let utc_date = (date now | date to-timezone "UTC" | format date "%Y-%m-%d")
  let base_url = $"($API_BASE_URL)/anthropic"

  let first = (invoke-statusline $dir --base-url $base_url)
  assert equal $first.run.exit_code 0 $first.run.stderr
  assert equal $first.flock_calls [
    (expected-flock-call $first.cache_dir $first.config $DAILY_SPEC.lock_name $DAILY_SPEC.refresh)
    (expected-flock-call $first.cache_dir $first.config $BILLING_SPEC.lock_name "source:billing")
  ]
  assert equal $first.calls [(daily-call $today)]
  let expected_url = (
    $"($BILLING_URL)"
    + $"?start=($utc_date)T00%3A00%3A00Z&end=($utc_date)T23%3A59%3A59Z&scope=user"
  )
  assert equal $first.curl_calls.0.args.0 $expected_url
  assert equal (open $first.daily_cache) (refreshed-daily $today)
  assert equal (open $first.remote_cache) (refreshed-remote $today)

  let second = (invoke-statusline $dir --base-url $base_url)
  assert equal $second.run.exit_code 0 $second.run.stderr
  assert equal $second.fields {
    block: ""
    daily: "Today: $40.75 / $198.11"
  }
}

def "test http cost source converts non-UTC local day window and skips missing token" [] {
  let tz_dir = (mktemp --directory)
  let tz_res = (
    invoke-statusline $tz_dir
      --base-url $"($API_BASE_URL)/anthropic"
      --tz "UTC-8"
      --no-ca
  )
  assert equal $tz_res.run.exit_code 0 $tz_res.run.stderr
  let curl_args = $tz_res.curl_calls.0.args
  assert ($curl_args.0 | str contains "T16%3A00%3A00Z&end=")
  assert ($curl_args.0 | str ends-with "T15%3A59%3A59Z&scope=user")
  assert not ("--cacert" in $curl_args)

  let no_tok_dir = (mktemp --directory)
  let no_tok = (
    invoke-statusline $no_tok_dir
      --base-url $"($API_BASE_URL)/anthropic"
      --no-token
  )
  assert equal $no_tok.run.exit_code 0 $no_tok.run.stderr
  assert equal $no_tok.curl_calls []
  assert equal ($no_tok.flock_calls | length) 1
}

def "test http fallback renders single Today and non-matching URL stays local" [] {
  let dir_local = (mktemp --directory)
  let base_url = $"($API_BASE_URL)/anthropic"
  invoke-statusline $dir_local --base-url $base_url --curl-mode "fail" | ignore
  let local_only = (invoke-statusline $dir_local --base-url $base_url --curl-mode "fail")
  assert equal $local_only.fields {
    block: ""
    daily: "Today: $40.75"
  }

  let dir_unmatched = (mktemp --directory)
  let today = (utc-today)
  let unmatched_url = $"($API_BASE_URL).evil.test/anthropic"
  let unmatched_first = (invoke-statusline $dir_unmatched --base-url $unmatched_url)
  assert equal $unmatched_first.run.exit_code 0 $unmatched_first.run.stderr
  assert equal $unmatched_first.curl_calls []
  assert equal $unmatched_first.flock_calls [
    (
      expected-flock-call
        $unmatched_first.cache_dir
        $unmatched_first.config
        $DAILY_SPEC.lock_name
        $DAILY_SPEC.refresh
    )
  ]
  assert equal $unmatched_first.calls [(daily-call $today)]

  let unmatched_second = (invoke-statusline $dir_unmatched --base-url $unmatched_url)
  assert equal $unmatched_second.run.exit_code 0 $unmatched_second.run.stderr
  assert equal $unmatched_second.fields {
    block: ""
    daily: "Today: $40.75"
  }

  let dir_official = (mktemp --directory)
  let cache_dir = ($dir_official | path join "cache")
  mkdir $cache_dir
  (cached-usage $today) | save ($cache_dir | path join $CCUSAGE_SPEC.cache_name)
  let official = (invoke-statusline $dir_official --base-url "https://api.anthropic.com/")
  assert equal $official.run.exit_code 0 $official.run.stderr
  assert equal $official.curl_calls []
  assert equal $official.fields {
    block: "Block: $4.50 (2h5m left, $1.75/h)"
    daily: "Today: $8.25"
  }
}

def "test command cost source renders Today end-to-end" [] {
  let dir = (mktemp --directory)
  let extra = {
    local: {
      provider: "none"
    }
    cost_sources: [
      {
        id: "cmd-float"
        match: {}
        source: {
          type: "command"
          argv: ["bash" "-c" 'printf "12.34\n"']
        }
      }
    ]
  }
  invoke-statusline $dir --extra-config $extra | ignore
  let rendered = (invoke-statusline $dir --extra-config $extra)
  assert equal $rendered.run.exit_code 0 $rendered.run.stderr
  assert equal $rendered.fields {
    block: ""
    daily: "Today: $12.34"
  }
}

# --------------------------------------------------------------------------------------------------
# Detached Async Refresh
# --------------------------------------------------------------------------------------------------

def "test detached background refresh returns stale cache without blocking" [] {
  let dir = (mktemp --directory)
  let today = (utc-today)
  let cache_dir = ($dir | path join "cache")
  mkdir $cache_dir
  let cache = ($cache_dir | path join $CCUSAGE_SPEC.cache_name)
  (cached-usage $today) | save $cache
  touch -d "5 minutes ago" $cache

  let result = (invoke-statusline $dir --async --lock-held)
  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.fields {
    block: "Block: $4.50 (2h5m left, $1.75/h)"
    daily: "Today: $8.25"
  }
}

# --------------------------------------------------------------------------------------------------
# Themes and NO_COLOR
# --------------------------------------------------------------------------------------------------

def "test theme preset and overrides style segments and separators" [] {
  let dir = (mktemp --directory)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["session" "context"]
      ]
    }
    theme: {
      preset: "catppuccin-latte"
      overrides: {
        accent: {
          fg: "#fe640b"
          bold: false
        }
      }
    }
  }

  let result = (invoke-statusline $dir --extra-config $extra_cfg)

  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.run.stderr ""
  assert ($result.run.stdout | str contains (ansi --escape "38;2;254;100;11m"))
  assert ($result.run.stdout | str contains (ansi --escape "38;2;23;146;153m"))
  assert ($result.run.stdout | str contains (ansi --escape "38;2;108;111;133m"))
  assert ($result.run.stdout | str contains (ansi --escape "38;2;172;176;190m"))
}

def "test no-color emits plain text with no ANSI escape sequences" [] {
  let dir = (mktemp --directory)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["session" "context"]
      ]
    }
    theme: {
      preset: "catppuccin-mocha"
    }
  }

  let result = (invoke-statusline $dir --extra-config $extra_cfg --no-color "1")

  assert equal $result.run.exit_code 0 $result.run.stderr
  assert equal $result.run.stderr ""
  assert equal $result.run.stdout ($result.run.stdout | ansi strip)
  assert equal $result.lines [
    "work"
    "Sess: $1.23 | Ctx: 0%"
  ]
}

def "test invalid theme warns on stderr, still renders, and refresh skips theme warnings" [] {
  let dir = (mktemp --directory)
  let extra_cfg = {
    layout: {
      rows: [
        ["dir"]
        ["session" "context"]
      ]
    }
    theme: {
      preset: "nonexistent"
      overrides: {
        info: "#fff"
      }
    }
  }

  let result = (invoke-statusline $dir --extra-config $extra_cfg)

  assert equal $result.run.exit_code 0
  assert ($result.run.stderr | str contains "unknown theme preset 'nonexistent'")
  assert ($result.run.stderr | str contains "invalid color '#fff'")
  assert equal $result.lines [
    "work"
    "Sess: $1.23 | Ctx: 0%"
  ]

  let refresh_run = with-env {
    CCUSAGE_MODE: "success"
    PATH: ($env.PATH | prepend $env.NU_TEST_STUBS)
    STUB_LOCK: $result.daily_lock
    STUB_LOG: ($dir | path join "refresh-calls.jsonl")
    TZ: "UTC"
  } {
    (
      ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --config $result.config
          --cache-dir $result.cache_dir
          --refresh "ccusage-daily"
      | complete
    )
  }

  assert equal $refresh_run.exit_code 0 $refresh_run.stderr
  assert equal $refresh_run.stderr ""
}

# --------------------------------------------------------------------------------------------------
# Multi-Agent Harness Support
# --------------------------------------------------------------------------------------------------

def "test agy payload auto-detects, maps session cost, hides block, and isolates cache" [] {
  let dir = (mktemp --directory)
  let work_dir = ($dir | path join "work")
  mkdir $work_dir
  let cache_dir = ($dir | path join "cache")
  mkdir $cache_dir
  let cfg_path = ($dir | path join "config.toml")
  (
    '
    [layout]
    rows = [
      ["dir"],
      ["model", "session", "block", "today"],
    ]
    '
    | str dedent
    | save --force --raw $cfg_path
  )

  let agy_spec = (ccusage-spec "antigravity")
  let agy_lock = ($cache_dir | path join $agy_spec.lock_name)
  let agy_cache = ($cache_dir | path join $agy_spec.cache_name)
  let stub_log = ($dir | path join "ccusage-calls.jsonl")
  let flock_log = ($dir | path join "flock-calls.jsonl")
  let payload = {
    conversation_id: "conversation-42"
    plan_tier: "pro"
    workspace: {current_dir: $work_dir}
    model: {
      id: "gemini-4-neon"
      display_name: "Gemini 4 Neon"
    }
    cost: {total_usd: 3.45}
  }

  let run_env = {
    CCUSAGE_MODE: "success"
    FLOCK_LOG: $flock_log
    NO_COLOR: "1"
    PATH: ($env.PATH | prepend $env.NU_TEST_STUBS)
    STUB_LOCK: $agy_lock
    STUB_LOG: $stub_log
    TZ: "UTC"
  }

  # First run populates the isolated antigravity daily cache synchronously.
  let first = with-env $run_env {
    $payload
    | to json --raw
    | (
      ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --config $cfg_path
          --cache-dir $cache_dir
          --sync-refresh
      | complete
    )
  }
  assert equal $first.exit_code 0 $first.stderr
  assert ($agy_cache | path exists)
  assert not (($cache_dir | path join $DAILY_SPEC.cache_name) | path exists)

  let second = with-env $run_env {
    $payload
    | to json --raw
    | (
      ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --config $cfg_path
          --cache-dir $cache_dir
          --sync-refresh
      | complete
    )
  }
  assert equal $second.exit_code 0 $second.stderr
  assert equal ($second.stdout | lines) [
    "work"
    "Gemini 4 Neon | Sess: $3.45 | Today: $15.25"
  ]
}

def "test explicit agent flag overrides detection and rejects unknown agent or refresh target" [] {
  let dir = (mktemp --directory)
  let cache_dir = ($dir | path join "cache")
  mkdir $cache_dir
  let cfg_path = ($dir | path join "config.toml")
  (
    '
    [local]
    provider = "none"

    [layout]
    rows = [["session"]]
    '
    | str dedent
    | save --force --raw $cfg_path
  )

  # Explicit --agent claude skips agy cost.total_usd normalization even with agy fields present.
  let override = with-env {NO_COLOR: "1"} {
    {
      plan_tier: "pro"
      cost: {total_usd: 3.45}
    }
    | to json --raw
    | (
      ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --agent "claude"
          --config $cfg_path
          --cache-dir $cache_dir
      | complete
    )
  }
  assert equal $override.exit_code 0 $override.stderr
  assert equal $override.stdout ""

  let bad_agent = with-env {NO_COLOR: "1"} {
    "{}"
    | (
      ^$nu.current-exe
        --no-config-file
        $SCRIPT
          --agent "nonexistent"
          --config $cfg_path
          --cache-dir $cache_dir
      | complete
    )
  }
  assert ($bad_agent.exit_code != 0)
  assert ($bad_agent.stderr | str contains "unknown agent harness: nonexistent")

  let bad_refresh = (
    ^$nu.current-exe
      --no-config-file
      $SCRIPT
        --config $cfg_path
        --cache-dir $cache_dir
        --refresh "ccusage:../escape"
    | complete
  )
  assert ($bad_refresh.exit_code != 0)
  assert ($bad_refresh.stderr | str contains "unknown ccusage subcommand: ../escape")
}
