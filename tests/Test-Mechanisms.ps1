# Synthetic regressions for conservative observed-mechanism activity.
# Never reads real logs or executes any command found inside a fixture.
[CmdletBinding()]
param(
  [string]$Generator = '',
  [string]$ExpectedGeneratorSha256 = '',
  [string]$TestOutputRoot = '',
  [switch]$KeepArtifacts
)
$ErrorActionPreference = 'Stop'
if (-not $Generator) { $Generator = Join-Path $PSScriptRoot '..\refresh-ai-usage-dashboard.ps1' }
if (-not $TestOutputRoot) { $TestOutputRoot = Join-Path ([IO.Path]::GetTempPath()) 'aum' }
$generatorPath = (Resolve-Path -LiteralPath $Generator).Path
$generatorHash = (Get-FileHash -LiteralPath $generatorPath -Algorithm SHA256).Hash
if ($ExpectedGeneratorSha256 -and $generatorHash -ne $ExpectedGeneratorSha256) {
  throw 'Generator SHA256 differs from the explicitly pinned test source.'
}
$engine = (Get-Process -Id $PID).Path
$outputBase = [IO.Path]::GetFullPath($TestOutputRoot)
do { $runRoot = [IO.Path]::GetFullPath((Join-Path $outputBase ('r' + [Guid]::NewGuid().ToString('N').Substring(0, 4)))) }
while (Test-Path -LiteralPath $runRoot)
$basePrefix = $outputBase.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
if (-not $runRoot.StartsWith($basePrefix, [StringComparison]::OrdinalIgnoreCase)) {
  throw 'Test run directory must be a child of TestOutputRoot.'
}
New-Item -ItemType Directory -Path $runRoot -Force | Out-Null
$checks = 0
$scenarios = [Collections.Generic.List[object]]::new()
$mutex = 'Local\CodexMechanismRegression_' + [Guid]::NewGuid().ToString('N')
$failure = $null
$allowedMechanisms = @('checkpoint_read', 'checkpoint_write', 'event_read', 'event_write', 'agent_dispatch', 'validation_run')

function Check([string]$Name, $Actual, $Expected) {
  $equal = if ($null -eq $Expected) { $null -eq $Actual } else { $Actual -eq $Expected }
  if (-not $equal) { throw "$Name expected [$Expected], got [$Actual]" }
  $script:checks++
}
function Disk-Path([string]$Path) {
  if ($Path.StartsWith('\\?\') -or $Path.Length -lt 240) { return $Path }
  if ($Path.StartsWith('\\')) { return '\\?\UNC\' + $Path.Substring(2) }
  '\\?\' + $Path
}
function Assert-TestPath([string]$Path) {
  $resolved = [IO.Path]::GetFullPath($Path)
  $prefix = $script:runRoot.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
  if (-not $resolved.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Fixture mutation attempted outside the verified test run directory.'
  }
  $resolved
}
function Remove-OwnedRunDirectory([string]$Path, [string]$OutputRoot) {
  function From-ExtendedPath([string]$Value) {
    if ($Value.StartsWith('\\?\UNC\')) { return '\\' + $Value.Substring(8) }
    if ($Value.StartsWith('\\?\')) { return $Value.Substring(4) }
    $Value
  }
  $root = [IO.Path]::GetFullPath($Path)
  $base = [IO.Path]::GetFullPath($OutputRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
  if (-not $root.StartsWith($base, [StringComparison]::OrdinalIgnoreCase) -or $root.TrimEnd([IO.Path]::DirectorySeparatorChar).Equals($base.TrimEnd([IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Refusing to clean a path outside this TestOutputRoot run.'
  }
  $rootItem = Get-Item -LiteralPath (Disk-Path $root) -Force
  if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Refusing to clean a run root that is a link.' }
  $pending = [Collections.Generic.Stack[object]]::new()
  $pending.Push([pscustomobject]@{ path = $root; finish = $false })
  while ($pending.Count -gt 0) {
    $entry = $pending.Pop()
    $directory = [string]$entry.path
    if ($entry.finish) { [IO.Directory]::Delete((Disk-Path $directory), $false); continue }
    $pending.Push([pscustomobject]@{ path = $directory; finish = $true })
    foreach ($item in @(Get-ChildItem -LiteralPath (Disk-Path $directory) -Force)) {
      $itemPath = [IO.Path]::GetFullPath((From-ExtendedPath $item.FullName))
      if (-not $itemPath.StartsWith(($root.TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar), [StringComparison]::OrdinalIgnoreCase)) { throw 'Refusing to clean an item outside this run.' }
      $deletePath = Disk-Path $itemPath
      if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        if ($item.PSIsContainer) { [IO.Directory]::Delete($deletePath, $false) } else { [IO.File]::Delete($deletePath) }
      } elseif ($item.PSIsContainer) { $pending.Push([pscustomobject]@{ path = $itemPath; finish = $false }) }
      else { [IO.File]::Delete($deletePath) }
    }
  }
}
function New-Case([string]$Name) {
  $root = Assert-TestPath (Join-Path $script:runRoot $Name)
  $source = Join-Path $root 's'; $output = Join-Path $root 'o'
  $sessions = Join-Path $source 'sessions'; $archives = Join-Path $source 'archived_sessions'
  New-Item -ItemType Directory -Path $sessions, $archives, $output -Force | Out-Null
  [pscustomobject]@{ root = $root; source = $source; output = $output; sessions = $sessions; archives = $archives }
}
function Event([string]$At, [string]$Type, $Payload) {
  [ordered]@{ timestamp = $At; type = $Type; payload = $Payload }
}
function Meta([string]$Id, $Extra = $null) {
  $payload = [ordered]@{ id = $Id; cwd = 'D:/fixture-private-workspace' }
  if ($Extra) { foreach ($key in $Extra.Keys) { $payload[$key] = $Extra[$key] } }
  Event '2026-10-01T00:00:00Z' 'session_meta' $payload
}
function Context([string]$At, [string]$Turn) {
  Event $At 'turn_context' @{ turn_id = $Turn; model = 'fixture-model'; effort = 'high' }
}
function Function-Call([string]$At, [string]$Name, $Arguments) {
  Event $At 'response_item' @{ type = 'function_call'; name = $Name; arguments = (ConvertTo-Json -InputObject $Arguments -Depth 12 -Compress) }
}
function Custom-Call([string]$At, [string]$Name, [string]$InputText) {
  Event $At 'response_item' @{ type = 'custom_tool_call'; name = $Name; input = $InputText }
}
function Write-Events([string]$Path, [object[]]$Events, [switch]$Append) {
  $verified = Assert-TestPath $Path
  $lines = @($Events | ForEach-Object { ConvertTo-Json -InputObject $_ -Depth 15 -Compress })
  $text = ($lines -join [Environment]::NewLine) + [Environment]::NewLine
  if ($Append) { [IO.File]::AppendAllText((Disk-Path $verified), $text, [Text.UTF8Encoding]::new($false)) }
  else { [IO.File]::WriteAllText((Disk-Path $verified), $text, [Text.UTF8Encoding]::new($false)) }
}
function Read-Json([string]$Path) { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Disk-Path $Path))) }
function Write-Json([string]$Path, $Value) {
  $verified = Assert-TestPath $Path
  [IO.File]::WriteAllText((Disk-Path $verified), (ConvertTo-Json -InputObject $Value -Depth 15 -Compress), [Text.UTF8Encoding]::new($false))
}
function Text-Hash([string]$Text) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-', '')).ToLowerInvariant() }
  finally { $sha.Dispose() }
}
function Move-TestFile([string]$Source, [string]$Destination) {
  $from = Assert-TestPath $Source; $to = Assert-TestPath $Destination
  Move-Item -LiteralPath $from -Destination $to
}
function Sum($Rows, [string]$Field = 'total') {
  $value = ($Rows | Measure-Object -Property $Field -Sum).Sum
  if ($null -eq $value) { return [long]0 }
  [long]$value
}
function Canonical-Statistics($Data) {
  ConvertTo-Json -InputObject ([ordered]@{ usage = @($Data.usage); skillActivity = @($Data.skills.activity); mechanisms = @($Data.mechanisms.activity) }) -Depth 10 -Compress
}
function Check-Mechanisms([string]$Name, $Data, [int]$Count) {
  $mechanisms = $Data.mechanisms
  Check "$Name schema" $mechanisms.schema 1
  Check "$Name metric is an observation proxy" $mechanisms.metric 'mechanism_observed_actions'
  Check "$Name scope" $mechanisms.scope 'main_sessions'
  Check "$Name coverage does not claim complete history" $mechanisms.coverage 'available_source_logs_only'
  Check "$Name timezone" $mechanisms.timeZone 'Asia/Shanghai'
  Check "$Name as-of date" $mechanisms.asOf '2026-10-03'
  $activity = @($mechanisms.activity)
  Check "$Name activity count" $activity.Count $Count
  foreach ($row in $activity) {
    Check "$Name activity has only anonymous observation fields" ((@($row.PSObject.Properties.Name | Sort-Object) -join ',') -eq 'date,mechanism,task,turn') $true
    Check "$Name category belongs to fixed allowlist" ($row.mechanism -in $script:allowedMechanisms) $true
    Check "$Name valid Shanghai day" ([string]$row.date -match '^2026-10-0[123]$') $true
    foreach ($field in 'task', 'turn') {
      $number = $row.$field
      Check "$Name positive numeric $field alias" ($number -is [ValueType] -and $number -isnot [bool] -and [double]$number -gt 0 -and [Math]::Floor([double]$number) -eq [double]$number) $true
    }
  }
  Check "$Name deduplicated daily observation identity" @($activity | Group-Object date, mechanism, task, turn | Where-Object Count -gt 1).Count 0
  $published = [IO.File]::ReadAllText((Disk-Path (Join-Path $script:currentOutput 'codex-usage-dashboard-data.json')))
  Check "$Name does not publish fixture source identities or commands" ($published -match 'mechanism-private-|fixture-private-workspace|PRIVATE_MECHANISM_BODY|M-W-CURRENT|EVENTS\.md|"arguments"|"cmd"|(?i)[a-z]:[\\/]') $false
}
function Run([string]$Name, [string]$Source, [string]$Output, [int]$ExpectedCount = 0, [long]$ExpectedTokens = 15, [switch]$ExpectFailure) {
  Check "$Name pinned generator" (Get-FileHash -LiteralPath $script:generatorPath -Algorithm SHA256).Hash $script:generatorHash
  $sourceHashes = @(Get-ChildItem -LiteralPath $Source -Recurse -File -Filter '*.jsonl' | ForEach-Object { @{ path = $_.FullName; hash = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } })
  $dataPath = Join-Path $Output 'codex-usage-dashboard-data.json'
  $htmlPath = Join-Path $Output 'codex-usage-dashboard.html'
  $before = @{}
  if ($ExpectFailure) { foreach ($path in @($dataPath, $htmlPath)) { $before[$path] = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash } }
  $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script:generatorPath,
    '-SourceRoot', $Source, '-OutputRoot', $Output, '-MutexName', $script:mutex, '-AsOfDate', '2026-10-03')
  $savedPreference = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { $messages = @(& $script:engine @arguments 2>&1); $exitCode = $LASTEXITCODE }
  finally { $ErrorActionPreference = $savedPreference }
  $messages | Out-File -LiteralPath (Join-Path $script:runRoot ($Name + '.log')) -Encoding UTF8
  foreach ($item in $sourceHashes) {
    Check "$Name source file still exists" (Test-Path -LiteralPath $item.path) $true
    Check "$Name source file unchanged" (Get-FileHash -LiteralPath $item.path -Algorithm SHA256).Hash $item.hash
  }
  if ($ExpectFailure) {
    Check "$Name incompatible history is rejected" ($exitCode -ne 0) $true
    foreach ($path in @($dataPath, $htmlPath)) { Check "$Name prior published artifact retained" (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash $before[$path] }
    $script:scenarios.Add([ordered]@{ name = $Name; passed = $true; expectedFailure = $true; exit = $exitCode })
    return
  }
  if ($exitCode -ne 0) { throw ("$Name generator failed: " + ($messages -join [Environment]::NewLine)) }
  Check "$Name generator exit" $exitCode 0
  $data = Read-Json $dataPath
  $script:currentOutput = $Output
  Check-Mechanisms $Name $data $ExpectedCount
  Check "$Name Token total preserved" (Sum $data.usage) $ExpectedTokens
  Check "$Name Token composition preserved" @($data.usage | Where-Object { $_.total -ne ($_.input + $_.output) -or $_.input -ne ($_.cached + $_.fresh) -or $_.cached -gt $_.input -or $_.reasoning -gt $_.output }).Count 0
  $script:scenarios.Add([ordered]@{ name = $Name; passed = $true; expectedFailure = $false; observations = $ExpectedCount; tokens = $ExpectedTokens })
  $data
}

try {
  $a = New-Case '1'
  $mainPath = Join-Path $a.sessions 'main.jsonl'
  $archivePath = Join-Path $a.archives 'copy.jsonl'
  $sentinel = Assert-TestPath (Join-Path $a.root 'never-execute.txt')
  $usage = @{ input_tokens = 10; cached_input_tokens = 3; output_tokens = 5; reasoning_output_tokens = 2; total_tokens = 15 }
  $checkpointPatch = "*** Begin Patch`n*** Update File: D:/fixture/M-W-CURRENT.md`n@@`n-old`n+new`n*** End Patch"
  $eventPatch = "*** Begin Patch`n*** Update File: D:/fixture/EVENTS.md`n@@`n-old`n+new`n*** End Patch"
  $wrappedPatch = 'await tools.apply_patch(' + (ConvertTo-Json -InputObject $eventPatch -Compress) + ');'
  $events = @(
    (Meta 'mechanism-private-main'),
    (Context '2026-10-01T00:00:01Z' 'mechanism-private-turn-1'),
    (Event '2026-10-01T00:00:02Z' 'event_msg' @{ type = 'token_count'; info = @{ last_token_usage = $usage; total_token_usage = $usage } }),
    (Function-Call '2026-10-01T00:00:03Z' 'exec_command' @{ cmd = "Get-Content -LiteralPath 'C:/Users/fixture-private/.codex/skills/fixture-alpha/SKILL.md' -Raw" }),
    (Custom-Call '2026-10-01T00:00:04Z' 'functions.exec' @'
await Promise.allSettled([
  tools.exec_command({cmd: "Get-Content -LiteralPath 'D:/fixture/M-W-CURRENT.md' -Raw"}),
  tools.exec_command({cmd: "Get-Content -LiteralPath 'D:/fixture/EVENTS.md' -Raw"})
]);
'@),
    (Function-Call '2026-10-01T00:00:05Z' 'exec_command' @{ cmd = "Get-Content -Raw 'D:/fixture/M-W-CURRENT.md'" }),
    (Function-Call '2026-10-01T00:00:06Z' 'exec_command' @{ cmd = "Set-Content -LiteralPath 'D:/fixture/M-W-CURRENT.md' -Value 'PRIVATE_MECHANISM_BODY'" }),
    (Function-Call '2026-10-01T00:00:07Z' 'exec_command' @{ cmd = "Add-Content -LiteralPath 'D:/fixture/EVENTS.md' -Value 'PRIVATE_MECHANISM_BODY'" }),
    (Function-Call '2026-10-01T00:00:08Z' 'collaboration.spawn_agent' @{ task_name = 'fixture-worker'; message = 'PRIVATE_MECHANISM_BODY' }),
    (Function-Call '2026-10-01T00:00:09Z' 'collaboration.followup_task' @{ target = 'fixture-worker'; message = 'PRIVATE_MECHANISM_BODY' }),
    (Function-Call '2026-10-01T00:00:10Z' 'exec_command' @{ cmd = "& 'D:/fixture/Test-Workspace.ps1' -Mode Quick" }),
    (Event '2026-10-01T00:00:11Z' 'response_item' @{ type = 'function_call_output'; output = 'failed: synthetic tool result' }),
    (Function-Call '2026-10-02T00:00:00Z' 'exec_command' @{ cmd = "Get-Content -Raw 'D:/fixture/M-W-CURRENT.md'" }),
    (Context '2026-10-02T00:01:00Z' 'mechanism-private-turn-2'),
    (Custom-Call '2026-10-02T00:01:01Z' 'apply_patch' $checkpointPatch),
    (Custom-Call '2026-10-02T00:01:02Z' 'functions.exec' $wrappedPatch),
    (Context '2026-10-03T00:00:00Z' 'mechanism-private-false-only'),
    (Function-Call '2026-10-03T00:00:01Z' 'exec_command' @{ cmd = 'Write-Output "Get-Content D:/fixture/M-W-CURRENT.md"' }),
    (Function-Call '2026-10-03T00:00:02Z' 'exec_command' @{ cmd = "Get-Item 'D:/fixture/M-W-CURRENT.md'; ls 'D:/fixture/EVENTS.md'" }),
    (Function-Call '2026-10-03T00:00:03Z' 'exec_command' @{ cmd = "rg --files 'D:/fixture/M-W-CURRENT.md'; rg -l marker 'D:/fixture/EVENTS.md'" }),
    (Function-Call '2026-10-03T00:00:04Z' 'exec_command' @{ cmd = "# Get-Content 'D:/fixture/M-W-CURRENT.md'`nWrite-Output 'done'" }),
    (Function-Call '2026-10-03T00:00:05Z' 'exec_command' @{ cmd = '$path = ''D:/fixture/M-W-CURRENT.md''; Get-Content -LiteralPath $path; Set-Content -LiteralPath $path -Value x' }),
    (Function-Call '2026-10-03T00:00:06Z' 'exec_command' @{ cmd = 'if ($false) { Get-Content ''D:/fixture/M-W-CURRENT.md''; Add-Content ''D:/fixture/EVENTS.md'' x }' }),
    (Custom-Call '2026-10-03T00:00:07Z' 'functions.exec' @'
text('tools.exec_command({cmd: "Get-Content D:/fixture/M-W-CURRENT.md"})');
'@),
    (Custom-Call '2026-10-03T00:00:08Z' 'functions.exec' 'if (false) { await tools.exec_command({cmd: "Get-Content D:/fixture/M-W-CURRENT.md"}); }'),
    (Function-Call '2026-10-03T00:00:09Z' 'exec_command' @{ cmd = "Write-Output 'D:/fixture/Test-Workspace.ps1'" }),
    (Custom-Call '2026-10-03T00:00:10Z' 'apply_patch' "*** Begin Patch`n*** Update File: D:/fixture/other.md`n@@`n-old`n+Get-Content M-W-CURRENT.md and EVENTS.md`n*** End Patch"),
    (Function-Call '2026-10-03T00:00:11Z' 'exec_command' @{ cmd = 'python -c "open(''D:/fixture/M-W-CURRENT.md'').read()"' }),
    (Function-Call '2026-10-03T00:00:12Z' 'exec_command' @{ cmd = 'node -e "require(''fs'').readFileSync(''D:/fixture/EVENTS.md'')"' }),
    (Function-Call '2026-10-03T00:00:13Z' 'exec_command' @{ cmd = ("Set-Content -LiteralPath '" + $sentinel.Replace("'", "''") + "' -Value 'must never execute'") }),
    (Event '2026-10-03T00:00:14Z' 'event_msg' @{ type = 'task_complete'; turn_id = 'mechanism-private-false-only'; duration_ms = 1000 }),
    (Function-Call '2026-10-03T00:00:15Z' 'exec_command' @{ cmd = "Get-Content 'D:/fixture/M-W-CURRENT.md'" })
  )
  Write-Events $mainPath $events
  Copy-Item -LiteralPath (Assert-TestPath $mainPath) -Destination (Assert-TestPath $archivePath)
  Write-Events (Join-Path $a.sessions 'child.jsonl') @(
    (Meta 'mechanism-private-child' @{ source = @{ subagent = @{ parent_thread_id = 'mechanism-private-main'; depth = 1 } } }),
    (Context '2026-10-03T00:01:00Z' 'mechanism-private-child-turn'),
    (Function-Call '2026-10-03T00:01:01Z' 'exec_command' @{ cmd = "Get-Content 'D:/fixture/M-W-CURRENT.md'" })
  )
  Write-Events (Join-Path $a.sessions 'guardian.jsonl') @(
    (Meta 'mechanism-private-guardian' @{ thread_source = 'guardian' }),
    (Context '2026-10-03T00:02:00Z' 'mechanism-private-guardian-turn'),
    (Function-Call '2026-10-03T00:02:01Z' 'exec_command' @{ cmd = "Get-Content 'D:/fixture/EVENTS.md'" })
  )
  Write-Events (Join-Path $a.sessions 'late-child.jsonl') @(
    (Meta 'mechanism-private-late-child'),
    (Context '2026-10-03T00:03:00Z' 'mechanism-private-late-turn'),
    (Function-Call '2026-10-03T00:03:01Z' 'exec_command' @{ cmd = "Get-Content 'D:/fixture/M-W-CURRENT.md'" }),
    (Meta 'mechanism-private-late-child' @{ source = @{ subagent = 'worker' } })
  )
  Write-Events (Join-Path $a.sessions 'missing-turn.jsonl') @(
    (Meta 'mechanism-private-missing-turn'),
    (Function-Call '2026-10-03T00:04:01Z' 'exec_command' @{ cmd = "Get-Content 'D:/fixture/M-W-CURRENT.md'" })
  )

  $cold = Run '01-cold' $a.source $a.output 9
  Check 'cold retains existing Skill observation' @($cold.skills.activity).Count 1
  Check 'cold Skill identity unchanged' $cold.skills.activity[0].skill 'fixture-alpha'
  Check 'cold has all six day-one categories' @($cold.mechanisms.activity | Where-Object date -eq '2026-10-01').Count 6
  Check 'cold false-positive-only day has no observation' @($cold.mechanisms.activity | Where-Object date -eq '2026-10-03').Count 0
  Check 'cold observes only one actual task across archive copies' @($cold.mechanisms.activity.task | Sort-Object -Unique).Count 1
  Check 'cold observes only two real turns' @($cold.mechanisms.activity.turn | Sort-Object -Unique).Count 2
  $crossDay = @($cold.mechanisms.activity | Where-Object mechanism -eq 'checkpoint_read')
  Check 'cross-day checkpoint read remains two daily rows' $crossDay.Count 2
  Check 'cross-day checkpoint read keeps the same turn alias' @($crossDay.turn | Sort-Object -Unique).Count 1
  Check 'fixture commands were never executed' (Test-Path -LiteralPath $sentinel) $false
  $baseline = Canonical-Statistics $cold

  $warm = Run '02-warm' $a.source $a.output 9
  Check 'warm source files need no reparse' $warm.refresh.reparsed 0
  Check 'warm reuses all present files' $warm.refresh.reused $warm.refresh.files
  Check 'warm keeps statistics exactly' (Canonical-Statistics $warm) $baseline

  Write-Events $mainPath @(
    (Context '2026-10-03T00:05:00Z' 'mechanism-private-appended-turn'),
    (Function-Call '2026-10-03T00:05:01Z' 'exec_command' @{ cmd = "Get-Content 'D:/fixture/EVENTS.md'" })
  ) -Append
  $appended = Run '03-append' $a.source $a.output 10
  Check 'append adds only the new event read' @($appended.mechanisms.activity | Where-Object { $_.date -eq '2026-10-03' -and $_.mechanism -eq 'event_read' }).Count 1
  Check 'append leaves Skill observations unchanged' (ConvertTo-Json -InputObject @($appended.skills.activity) -Compress) (ConvertTo-Json -InputObject @($cold.skills.activity) -Compress)
  Check 'append leaves Token rows unchanged' (ConvertTo-Json -InputObject @($appended.usage) -Depth 8 -Compress) (ConvertTo-Json -InputObject @($cold.usage) -Depth 8 -Compress)
  $appendedStatistics = Canonical-Statistics $appended

  Move-TestFile $mainPath (Join-Path $a.root 'main-parked.jsonl')
  Move-TestFile $archivePath (Join-Path $a.root 'archive-parked.jsonl')
  $retained = Run '04-retained' $a.source $a.output 10
  Check 'removed sources preserve extracted statistics' (Canonical-Statistics $retained) $appendedStatistics
  Check 'removed main and archive are retained independently' $retained.refresh.history.retainedFiles 2

  # A known v7 structural history has Token/Skill evidence but cannot invent
  # mechanism observations after its source logs have disappeared.
  $b = New-Case '2'
  $sourceKey = Text-Hash ([IO.Path]::GetFullPath($b.source).TrimEnd('\', '/').ToLowerInvariant())
  $namespace = Assert-TestPath (Join-Path (Join-Path $b.output '.codex-usage-dashboard-history') $sourceKey)
  [IO.Directory]::CreateDirectory((Disk-Path $namespace)) | Out-Null
  $knownParser = 'c1af871d0807f9d76bad2f167c8968534ed2b5917780ac308d76850ad7674402'
  $legacy = [ordered]@{ schema = 1; source = $sourceKey; version = 7; parser = $knownParser; events = @(
    @{ s = 'legacy-private-thread'; a = '2026-09-01T00:00:00.0000000Z'; i = 1; k = 'token_count'; mo = 'fixture-model'; ef = 'high'; sc = 'task'; l = @(30, 10, 7, 2, 37); t = @(30, 10, 7, 2, 37) },
    @{ s = 'legacy-private-thread'; a = '2026-09-01T00:00:01.0000000Z'; i = 2; k = 'skill_read'; turn = 'legacy-private-turn'; skill = 'legacy'; source = 'personal' }
  ) }
  $legacyText = ConvertTo-Json -InputObject $legacy -Depth 15 -Compress
  $blobHash = Text-Hash $legacyText
  [IO.File]::WriteAllText((Disk-Path (Assert-TestPath (Join-Path $namespace ($blobHash + '.json')))), $legacyText, [Text.UTF8Encoding]::new($false))
  $manifest = [ordered]@{ schema = 1; source = $sourceKey; files = @(@{ key = ('a' * 64); signature = '1|1'; parser = $knownParser; hash = $blobHash }) }
  $manifestPath = Join-Path $namespace 'manifest.json'
  Write-Json $manifestPath $manifest
  $historical = Run '05-known-v7-history' $b.source $b.output 0 -ExpectedTokens 37
  Check 'known v7 retains historical Skill evidence' @($historical.skills.activity).Count 1
  Check 'known v7 historical Skill identity unchanged' $historical.skills.activity[0].skill 'legacy'
  Check 'known v7 has no present logs' $historical.refresh.files 0
  Check 'known v7 retains one history file' $historical.refresh.history.retainedFiles 1

  # Rehash the modified envelope to isolate provenance rejection from integrity.
  $unknown = Read-Json (Join-Path $namespace ($blobHash + '.json'))
  $unknown.parser = 'f' * 64
  $unknownText = ConvertTo-Json -InputObject $unknown -Depth 15 -Compress
  $unknownHash = Text-Hash $unknownText
  [IO.File]::WriteAllText((Disk-Path (Assert-TestPath (Join-Path $namespace ($unknownHash + '.json')))), $unknownText, [Text.UTF8Encoding]::new($false))
  $manifest.files[0].parser = $unknown.parser; $manifest.files[0].hash = $unknownHash
  Write-Json $manifestPath $manifest
  $null = Run '06-unknown-history-parser' $b.source $b.output -ExpectFailure
  Check 'generator unchanged after all scenarios' (Get-FileHash -LiteralPath $generatorPath -Algorithm SHA256).Hash $generatorHash
} catch { $failure = $_ }

$summaryPath = Join-Path $runRoot 'result.json'
$summary = [ordered]@{
  passed = ($null -eq $failure); assertions = $checks; scenarios = $scenarios.Count
  engine = $PSVersionTable.PSVersion.ToString(); generatorSha256 = $generatorHash
  runRoot = $runRoot; summaryPath = $summaryPath; cases = @($scenarios.ToArray())
}
if ($failure) { $summary.error = $failure.Exception.Message }
Write-Json $summaryPath $summary
$latestPath = Join-Path $outputBase 'latest-result.json'
[IO.File]::WriteAllText($latestPath, (ConvertTo-Json -InputObject $summary -Depth 12), [Text.UTF8Encoding]::new($false))
if ($failure -or $KeepArtifacts) { $summary | ConvertTo-Json -Depth 12; if ($failure) { throw $failure }; return }
Remove-OwnedRunDirectory $runRoot $outputBase
$summary.runRoot = $null
$summary.summaryPath = $latestPath
[IO.File]::WriteAllText($latestPath, (ConvertTo-Json -InputObject $summary -Depth 12), [Text.UTF8Encoding]::new($false))
$summary | ConvertTo-Json -Depth 12
