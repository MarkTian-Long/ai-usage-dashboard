# Local-only v1 bridge regressions. Stage just code and synthetic examples.
[CmdletBinding()]
param([string]$Generator='', [string]$WebRoot='', [string]$TestOutputRoot='')
$ErrorActionPreference='Stop'
if(-not $Generator){$Generator=Join-Path $PSScriptRoot '..\refresh-ai-usage-dashboard.ps1'}
if(-not $WebRoot){$WebRoot=Join-Path (Split-Path -Parent $Generator) 'web'}
if(-not $TestOutputRoot){$TestOutputRoot=Join-Path ([IO.Path]::GetTempPath()) 'aud'}
$base=[IO.Path]::GetFullPath($TestOutputRoot).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
do {$run=[IO.Path]::GetFullPath((Join-Path $base ('t'+[Guid]::NewGuid().ToString('N').Substring(0,6))))} while(Test-Path -LiteralPath $run)
if(-not $run.StartsWith($base,[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid fixture path'}
$hostVersion=$PSVersionTable.PSVersion.ToString()
$generatorCopy=Join-Path $run 'g.ps1'
$mutex='Local\DeliveryFixture_'+[Guid]::NewGuid().ToString('N')
$source=Join-Path $run 's'
$other=Join-Path $run 'u'
$output=Join-Path $run 'o'
$folder=Join-Path $source 'user-work\harness-maintenance\work\delivery-evidence'
$summary=Join-Path $folder 'summary.json'
$utf8=[Text.UTF8Encoding]::new($false)
$checks=0
function Assert-Fixture([bool]$Pass,[string]$Name) {
  if(-not $Pass){throw "Synthetic delivery check failed ($Name)"}
  $script:checks++
}
function Publish-Fixture([string]$Name,[string]$Root,[string]$Status,[int]$Rows) {
  $messages=@(& $generatorCopy -SourceRoot $Root -OutputRoot $output -MutexName $mutex -AsOfDate '2026-12-27' *>&1)
  Assert-Fixture ($messages.Count -eq 1 -and $messages[0] -match '^\{"status":"ready","files":[01],"reused":[01],"reparsed":[01],"cacheVersion":8\}$') "$Name cli"
  $raw=[IO.File]::ReadAllText((Join-Path $output 'codex-usage-dashboard-data.json'))
  Assert-Fixture ($raw -notmatch 'SYNTH_PRIVATE|fixture-thread|fixture-turn|summary[.]json|delivery-evidence|[a-z]:[\\/]') "$Name privacy"
  $data=ConvertFrom-Json -InputObject $raw
  $d=$data.delivery
  Assert-Fixture ($d.schema -eq 1 -and $d.status -ceq $Status -and $d.rows -is [array] -and $d.rows.Count -eq $Rows) "$Name state"
  Assert-Fixture ((@($d.PSObject.Properties.Name|Sort-Object) -join ',') -ceq 'asOf,rows,schema,status') "$Name fields"
  if($Status -in 'missing','invalid'){Assert-Fixture ($null -eq $d.asOf) "$Name unavailable"}
  if($Root -eq $source){
    Assert-Fixture ($data.usage.Count -eq 1 -and $data.usage[0].total -eq 15 -and $data.mechanisms.activity.Count -eq 1 -and $data.mechanisms.activity[0].mechanism -eq 'agent_dispatch') "$Name preserved"
  }
  return $raw
}
# Never enter cleanup for a directory that already existed.
$null=New-Item -ItemType Directory -Path $run -ErrorAction Stop
try {
  foreach($dir in $folder,$output,$other,"$source\sessions","$run\web"){[void][IO.Directory]::CreateDirectory($dir)}
  Copy-Item -LiteralPath $Generator -Destination $generatorCopy
  foreach($file in 'dashboard.html','dashboard.css','dashboard.js','skill-descriptions.zh-CN.js'){
    Copy-Item -LiteralPath (Join-Path $WebRoot $file) -Destination (Join-Path "$run\web" $file)
  }
  $events=@'
{"timestamp":"2026-12-25T12:00:00Z","type":"session_meta","payload":{"id":"fixture-thread"}}
{"timestamp":"2026-12-25T12:00:01Z","type":"turn_context","payload":{"turn_id":"fixture-turn","model":"synthetic","effort":"high"}}
{"timestamp":"2026-12-25T12:00:02Z","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":10,"cached_input_tokens":3,"output_tokens":5,"reasoning_output_tokens":2,"total_tokens":15},"total_token_usage":{"input_tokens":10,"cached_input_tokens":3,"output_tokens":5,"reasoning_output_tokens":2,"total_tokens":15}}}}
{"timestamp":"2026-12-25T12:00:03Z","type":"response_item","payload":{"type":"function_call","name":"collaboration.spawn_agent","arguments":"{}"}}
'@
  [IO.File]::WriteAllText("$source\sessions\sample.jsonl",$events+[Environment]::NewLine,$utf8)
  $null=Publish-Fixture 'missing' $source 'missing' 0
  $row='{"date":"2026-12-26","origin":"prospective","eligible":4,"first":3,"known":2,"usable":1,"rework":1,"feedbackKnown":3,"corrected":1,"corrections":2,"proactive":4,"recurrenceChecks":5,"recurrences":1,"incomparable":2,"diagnosticChecks":2,"diagnosticReturns":1,"firstTimeN":3,"firstTimeMs":1120,"timeN":1,"timeMs":500,"tokenN":2,"tokens":987,"issues":0}'
  $review=$row.Replace('"prospective"','"retrospective"')
  $zero=[regex]::Replace($row,':[0-9]+',':0')
  $diag=$zero.Replace('2026-12-26','2026-12-27').Replace('"diagnosticChecks":0','"diagnosticChecks":1')
  $baseText='{"schema":1,"status":"ok","asOf":"2026-12-27T01:02:03+08:00","rows":['+$row+']}'
  $ok=$baseText.Replace($row,"$row,$review,$diag").Replace('"ok"','"partial"').Replace('03+08','03.123456+08')
  [IO.File]::WriteAllText($summary,$ok,[Text.UTF8Encoding]::new($true))
  $raw=Publish-Fixture 'partial' $source 'partial' 3
  Assert-Fixture ($raw.Contains('"asOf":"2026-12-27T01:02:03.123456+08:00"')) 'fraction and offset'
  $rows=(ConvertFrom-Json -InputObject $raw).delivery.rows
  Assert-Fixture ($rows[0].origin -ceq 'prospective' -and $rows[1].origin -ceq 'retrospective' -and $rows[2].eligible -eq 0 -and $rows[2].diagnosticChecks -eq 1) 'separate origins and diagnostic'
  $expected=ConvertFrom-Json -InputObject $row
  Assert-Fixture (@($rows[0].PSObject.Properties.Name).Count -eq 23) 'closed row fields'
  foreach($key in $expected.PSObject.Properties.Name){Assert-Fixture ($rows[0].$key -ceq $expected.$key) "roundtrip $key"}
  $null=Publish-Fixture 'alternate root' $other 'missing' 0
  [IO.File]::WriteAllText($summary,$baseText.Replace($row,''),$utf8)
  $null=Publish-Fixture 'empty' $source 'ok' 0
  [IO.File]::WriteAllText($summary,'{"schema":1,"status":"missing","asOf":null,"rows":[]}',$utf8)
  $null=Publish-Fixture 'upstream missing' $source 'missing' 0
  [IO.File]::WriteAllText($summary,$baseText.Replace('"issues":0','"issues":0,"note":"SYNTH_PRIVATE"'),$utf8)
  $null=Publish-Fixture 'forbidden field' $source 'invalid' 0
  [IO.File]::WriteAllText($summary,$baseText,$utf8)
  $null=Publish-Fixture 'restored' $source 'ok' 1
  $cases=@(
    @('"schema":1','"schema":2'), @('"schema":1','"schema":true'), @('"schema":1','"schema":1,"schema":1'),
    @('"status":"ok"','"status":"missing"'), @('"ok"','"SYNTH_PRIVATE"'), @('"ok"','"ok","path":"SYNTH_PRIVATE"'),
    @('2026-12-26','2026-02-30'), @('2026-12-26','2026-12-28'), @('2026-12-27','2026-12-28'),
    @('01:02:03','24:12:00'), @('03+08','03.1234567+08'), @('+08:00','Z'), @('prospective','SYNTH_PRIVATE'),
    @('"issues":0','"issues":0,"issues":0'), @('"issues":0','"issue":0'), @(',"issues":0',''), @($row,$zero),
    @('"known":2','"known":1'), @('"first":3','"first":1'), @('"first":3','"first":5'),
    @('"feedbackKnown":3','"feedbackKnown":5'), @('"corrected":1','"corrected":4'), @('"corrected":1','"corrected":0'),
    @('"corrections":2','"corrections":0'), @('"proactive":4','"proactive":5'), @('"recurrences":1','"recurrences":6'),
    @('"diagnosticReturns":1','"diagnosticReturns":3'), @('"firstTimeN":3','"firstTimeN":4'), @('"firstTimeN":3','"firstTimeN":0'), @('"timeN":1','"timeN":3'), @('"timeN":1','"timeN":0'),
    @('"tokenN":2','"tokenN":0'), @('"tokenN":2','"tokenN":3'), @($row,"$row,$row"),
    @($row,($row+','+$review.Replace('"tokens":987','"tokens":9007199254740991'))),
    @($row,'null'), @($row,($row+',')), @($row,'{"note":"SYNTH_PRIVATE"}')
  )
  foreach($value in 'true','false','null','-1','1.0','0.1','01','1e2','"1"','[1]','{}','9007199254740992'){$cases+=,@('"tokens":987',('"tokens":'+$value))}
  $bad=0
  foreach($pair in $cases){
    $sample=$baseText.Replace($pair[0],$pair[1])
    Assert-Fixture ($sample -cne $baseText) "mutated $bad"
    [IO.File]::WriteAllText($summary,$sample,$utf8)
    $rejected=$false
    try {$null=[AiUsageDeliveryV1]::Read($summary,'2026-12-27')} catch {$rejected=$true}
    Assert-Fixture $rejected "invalid $bad"
    $bad++
  }
  [IO.File]::WriteAllBytes($summary,[byte[]](0xff,0xfe,0x01))
  $null=Publish-Fixture 'invalid encoding' $source 'invalid' 0
  [IO.File]::WriteAllBytes($summary,[byte[]]::new(8MB+1))
  $null=Publish-Fixture 'oversize' $source 'invalid' 0
  $result=[ordered]@{status='pass';host=$hostVersion;checks=$checks;invalidCases=$bad;sha256=(Get-FileHash -LiteralPath $generatorCopy -Algorithm SHA256).Hash}|ConvertTo-Json -Compress
} finally {
  if((Test-Path -LiteralPath $run -PathType Container) -and $run.StartsWith($base,[StringComparison]::OrdinalIgnoreCase) -and
     ([IO.Path]::GetFileName($run) -cmatch '^t[0-9a-f]{6}$') -and -not ((Get-Item -LiteralPath $run -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){
    # Windows PowerShell 5.1 needs an extended path for deeply nested history files.
    $cleanupPath=if($PSVersionTable.PSVersion.Major -eq 5 -and $run -match '^[A-Za-z]:\\'){'\\?\'+$run}else{$run}
    Remove-Item -LiteralPath $cleanupPath -Recurse -Force -ErrorAction Stop
  }
}
# Never report success before cleanup completes.
$result
