[CmdletBinding()]
param([string]$DashboardRoot,[switch]$SourceOnly)
if(-not $DashboardRoot){$DashboardRoot=Split-Path -Parent $PSScriptRoot}
$ErrorActionPreference='Stop'
$source=Join-Path $DashboardRoot 'web'
$html=[IO.File]::ReadAllText((Join-Path $source 'dashboard.html'))
$css=[IO.File]::ReadAllText((Join-Path $source 'dashboard.css'))
$js=[IO.File]::ReadAllText((Join-Path $source 'dashboard.js'))
$content=$html+$css+$js
$markers=@('dashboard-ui-contract-v1','Token 构成占比','模型 Token 占比','推理强度 Token 占比','Reasoning 为 Output 子集',
  'dashboard-skill-contract-v1','Skill 说明读取','可观测代理指标','不代表实际调用或任务成功','涉及任务（会话）','Asia/Shanghai',
  'data-page="skill"','id="skillRows"','id="usageFilters"','skill-count::before')
$markers+=@('dashboard-skill-explorer-v2','id="skillFilters"','id="skillCards"','id="skillTrend"','id="skillSources"',
  'id="skillExport"','导出审计快照','不是完整安装清单','跨 Skill 去重','skillAuditSnapshot')
$markers+=@('id="skillYAxis"','id="skillTrendReadout"','id="skillInspectDate"','id="skillMetadataNote"',
  'skill-bar-value','展开完整简介','不是历史版本','metadataAsOf')
$markers+=@('id="usagePreset"','id="usageRangeError"','全部模型','全部推理强度','currentDescriptionZh','展开中英对照','中文释义')
$markers+=@('dashboard-usage-scope-v1','id="usageScope"','id="usageScopeNote"','任务用量（含子代理）','自动安全审查',
  'usageScopeSchema','不代表官方套餐额度占比','按实际线程 ID 去重','Token 统计范围数据格式无效')
$markers+=@('id="skillScope"','id="skillCategory"','id="skillComposer"','id="skillPromptPreview"','id="skillCopyPrompt"',
  'inventoryAsOf','directoryState','SKILL_CATEGORIES','SKILL_WORKFLOWS','BUNDLE_KEY','known_local_skill_roots')
$markers+=@('data-skill-scope="inventory"','data-skill-scope="history"','data-skill-scope="combined"',
  'id="skillCustomDates"','id="skillMoreFilters"','id="skillMoreCount"','id="skillActiveFilters"','id="skillMobileSort"','id="skillSortDirection"',
  'chooseSkillScope','chooseSkillSort','syncSkillFilterControls','data-skill-sort','aria-sort=')
if(-not $html.Contains('//__SKILL_DESCRIPTIONS_ZH__')){throw 'Source UI missing the local Chinese description asset placeholder.'}
if($html.Contains('data-range=')){throw 'Date presets must have one primary select in each filter group.'}
if(-not $html.Contains('<option value="task" selected>任务用量（含子代理）</option><option value="auto_review">自动安全审查</option><option value="all">全部 Token</option>')){throw 'Token scopes must expose task, automatic safety review and all raw tokens with task as default.'}
if($html.IndexOf('id="usageScope"') -le $html.IndexOf('id="end"') -or $html.IndexOf('id="usageScope"') -ge $html.IndexOf('id="model"')){throw 'Token scope must follow dates and precede model selection.'}
foreach($id in 'skillScope','skillSort'){
  if($html -notmatch ('<input\b(?=[^>]*\bid="'+$id+'")(?=[^>]*\btype="hidden")[^>]*>')){throw "Skill compact filter state must remain a hidden input: $id"}
}
$observation=[regex]::Match($html,'(?s)<select\b[^>]*\bid="skillObservation"[^>]*>(.*?)</select>').Groups[1].Value
$observationValues=@([regex]::Matches($observation,'<option\b[^>]*\bvalue="([^"]+)"') | ForEach-Object {$_.Groups[1].Value})
if(($observationValues -join ',') -ne 'all,active,unobserved,review'){throw 'Skill observations must expose the four compact choices, with exact reasons kept in the rows.'}
$mobileSort=[regex]::Match($html,'(?s)<select\b[^>]*\bid="skillMobileSort"[^>]*>(.*?)</select>').Groups[1].Value
$mobileSortValues=@([regex]::Matches($mobileSort,'<option\b[^>]*\bvalue="([^"]+)"') | ForEach-Object {$_.Groups[1].Value})
if(($mobileSortValues -join ',') -ne 'reads,tasks,recent,name'){throw 'Mobile Skill sorting must separate four fields from its direction control.'}
$markers+=@('dashboard-mechanism-contract-v1','data-page="mechanism"','机制使用','mechanism_observed_actions','validateMechanisms')
foreach($marker in $markers){
  if(-not $content.Contains($marker)){throw "UI contract missing: $marker"}
}
$pagePath=Join-Path $DashboardRoot 'codex-usage-dashboard.html'
if((-not $SourceOnly) -and (Test-Path -LiteralPath $pagePath)){
  $page=[IO.File]::ReadAllText($pagePath)
  foreach($marker in $markers){
    if(-not $page.Contains($marker)){throw "Generated UI contract missing: $marker"}
  }
}
if($SourceOnly){Write-Output 'PASS: dashboard source UI markers. Generated output was not checked.'}
else{Write-Output 'PASS: dashboard source and generated UI markers (when generated output exists).'}
