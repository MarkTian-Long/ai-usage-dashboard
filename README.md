# AI Usage Dashboard

[中文](README.md) | [English](README.en.md)

AI 使用看板支持 Codex 和可选的 DSH。在 Windows 本地只读扫描 Codex JSONL，在 `http://127.0.0.1:8765/` 展示 Token、任务、压缩统计、Skill 说明读取与机制动作观测。Skill 指标仅从工具调用中识别读取 `SKILL.md` 的命令，不代表实际调用或任务成功。它不读取认证文件、不上传数据，不保存或显示会话正文、完整工具参数或工具输出；用户名和本机绝对路径不明文保存或显示。续读所需的工作目录等上下文仅由当前 Windows 用户的 DPAPI 加密保存在本机。

## 跨工具统计

在“跨工具统计 · Codex + DSH”中可按日期查看合计或单个工具。合计视图显示每日用量和各工具占比。单独选择 DSH 或 Codex 后，“全部历史”从该工具首条可见记录开始，可查看单日峰值、日均、会话均值和缓存读取占输入的比例。日均只计有记录的日期。切换趋势指标只改变图表。

前四个页签仍展示 Codex。跨工具统计取 Codex 任务用量（含普通子代理），排除自动安全审查。DSH 取所选目录现存的 v4 会话和子代理，按上海日期汇总。只合计已观测 Token，分词、日志覆盖、价格和额度规则可能不同。没有记录的日期不能推断用量为零。来源不完整时不展示两种工具的占比。

在本机未跟踪的 codex-usage-dashboard.local.psd1 中保留 SourceRoot，按示例添加 DshSessionRoot 与 DshNodePath，分别指向本地 DSH 的 sessions 目录和支持 Zstandard 的 Node.js 24+ 可执行文件。刷新时只在 Codex 来源与配置相同时运行 tools/dsh-usage.cjs。移除两个可选项后再刷新即可停止读取。无需新增常驻服务。

DSH 逐帧读取 .zstd，只计 assistant/message.data.usage，避免重复计入流式块。继承会话排除创建前的前缀，同一会话相同序号去重。输入含缓存读取和写入，总量为输入加输出。记录数不能代替请求成功数。没有保存标题、原始标识、提示词、响应或工具参数。匿名会话编号仅在本次快照中有效。DSH 每次刷新按现存文件重算，不合并 Codex 留存库。源文件移除会缩短可见历史。缺少来源、损坏、未知格式或部分读取时查看页面提示。单文件上限 128 MiB，单帧解压上限 64 MiB。

遇到写入未完成的压缩帧，会跳过所属文件并提示部分读取，写入完成后可重新刷新。Codex 留存统计按小批量并行读取和校验，按清单顺序合并与去重。缓存和留存文件格式不变。

## 仓库边界

本仓库追踪生成器、回环服务、静态界面、合成测试和运行说明。下列内容均被 `.gitignore` 排除：

- 本机生成的 HTML、数据 JSON、增量缓存和服务日志；
- 按数据源隔离保存的本地统计历史；
- `codex-usage-dashboard.local.psd1` 中的本机源目录；
- 本机验收记录和含实际观测量值的原始说明；
- 测试临时目录、依赖目录和环境文件。

因此，克隆项目后需要先创建本地配置；示例文件不包含真实路径。现有配置、生成物和缓存保留 `codex-usage-dashboard` 名称，兼容已安装的本机数据和设置。

## 首次运行

前提：Windows、Windows PowerShell 5.1 或 PowerShell 7。前端行为测试还需要 Node.js。

```powershell
Copy-Item .\codex-usage-dashboard.local.psd1.example .\codex-usage-dashboard.local.psd1
# 编辑本地配置；SourceRoot 指向本机 Codex 数据目录。
powershell -NoProfile -ExecutionPolicy Bypass -File .\refresh-ai-usage-dashboard.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\start-ai-usage-dashboard-service.ps1
```

浏览器打开 `http://127.0.0.1:8765/`。服务只监听 IPv4 loopback；手动刷新使用 `POST /api/refresh` 并携带 `X-Codex-Dashboard: 1`。

已有 PowerShell 7 时，可在本机配置的 `PowerShellPath` 指定其本地 `pwsh.exe`，让维护入口与刷新子进程使用同一运行时，避免计划任务继承旧 PATH 后仍使用 Windows PowerShell。留空或路径失效时依次使用 PATH 中的 `pwsh`、Windows PowerShell；本项目不自动安装运行时。刷新耗时以点击至新版数据可见衡量，暖缓存表现不代表大文件变更或迁移也能稳定在 20 秒内。

## 自动维护（可选）

运行 `register-ai-usage-dashboard-maintenance.ps1` 会为当前用户登记每分钟一次的短时计划任务。它通过隐藏的 WScript 启动器运行，不弹出 PowerShell 控制台；检查回环端口并在服务缺失时重新启动。若当前小时尚无已提交数据版本，则通过本地 API 刷新并核对磁盘版本。失败后下一分钟重试，任务在电池供电时也会运行。已打开页面每 30 秒轮询一次新版本。此任务只在当前用户已登录时运行；注销期间不运行，重新登录后恢复。用 `-Remove` 可移除任务。

## Token 与请求统计范围

默认展示“任务用量（含子代理）”，包含主任务及普通子代理。“自动安全审查”单独展示 guardian 审批线程；“全部 Token”保留两类原始用量。日期、统计范围、模型与推理强度共同作用于 Token、请求和上下文压缩；这些原始 Token 占比不代表官方套餐额度或付费比例。

归属优先使用 `session_meta.id` 的实际线程身份，缺失时才使用 `session_id`；父任务标识不作为子线程的身份。模型与强度在读取该线程的上下文及设置时绑定到每条记录，首次设置前的 Token 也可由此前的 `turn_context` 归属。活动与归档的同线程副本按相邻数值状态去重；会话数按实际线程计数。

Token 优先使用 `token_count` 的消耗记录；存在逐请求 `token_usage_record`、却缺少对应消耗记录时，按响应身份去重补计。已匹配响应、活动/归档重复响应及同实际线程的已覆盖数值状态不会再相加。逐请求记录的父任务标识不替代实际线程身份；补计数量可在统计说明查看。

事件缓存版本 8 加入机制动作事件，现存日志按新规则重建缓存；精确已知指纹的 v7 留存历史继续保留原 Token/Skill 统计，无法补造已消失的机制记录。v5/v6 分别缺少实际线程归属或逐请求消耗信息，需要从原日志重建。没有分类的旧数据快照明确显示全部 Token，刷新后才能使用分开的范围。无效核心数值、日期、身份、状态或时长会使新快照被拒绝，页面保留上一份有效统计。

### 日志迁移后的历史保留

每次成功读取的精简统计事件另存于 `.codex-usage-dashboard-history/`，按规范化后的 `SourceRoot` 哈希隔离。源 JSONL 后续被 Codex 迁移、归档或移走时，刷新仍合并已保留事件，并按线程、响应与数值状态去重；不按某个版本日期硬切，也不直接相加旧快照总量。源文件恢复时优先读取当前文件，替换同路径的留存版本。历史仅含结构性身份、时间、归属和计数，不含会话正文、完整工具参数或原始响应 ID，也不进入 GitHub。

若升级前历史已经消失，但同一输出目录还保留兼容事件缓存，可在确认这些缓存属于当前数据源后执行一次：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\run-ai-usage-dashboard-refresh.ps1 -RecoverHistoricalCaches
```

这个显式恢复入口仅导入当前版本及读取指纹兼容的缓存；未知版本、未知指纹或损坏缓存跳过并在统计说明报告。普通刷新不自动导入未绑定数据源的旧缓存，避免切换数据源时串入另一份历史。已提交历史损坏或无法兼容、且原日志缺失时，刷新失败并保留上一份有效数据，不悄悄缩短历史。没有原日志、兼容缓存或已保留统计事件的日期，不能据此补成零，也不能保证完整恢复。

`.codex-usage-dashboard-cache/` 用于加速，HTML 与数据 JSON 可重新生成；`.codex-usage-dashboard-history/` 在原日志迁移后可能成为统计事件的唯一副本，应随本机私有备份保存，不能当作可随意清理的缓存。历史使用不可变事件块和成功提交的清单，失败刷新不覆盖已提交历史；旧块目前不自动清理。它不是 Codex 原始聊天备份。首次安装在历史迁移之后且没有兼容缓存的机器，不能仅从本项目代码重建已消失的用量。

刷新按文件复用提取缓存。UTF-8 日志仅追加且完整旧前缀、事件缓存和续读状态校验一致时，只解析新增部分；截短、改写、状态异常或不支持编码时整份重读。续读上下文由本机当前用户加密保护；缺失时可重建。结构事件每轮仍严格校验、去重与汇总，留存历史每轮检查完整性。校验、事件合并和 Token/任务汇总使用内存中的 .NET 辅助代码；紧凑事件记录及已覆盖记录的释放降低内存占用。上述刷新加速不增加安装或后台任务，也不额外改变统计定义或缓存格式；机制事件的 v8 升级边界见前文。解析量、前缀校验量及分阶段耗时见 [刷新成本说明](docs/skill-read-metrics.md#刷新成本频率与数据增长)。

## Skill 说明读取

默认展示当前 Skill，搜索与日期常显，自定义起止日期按需展开。来源、用途和四类观察项放在更多筛选，折叠后仍展示已选条件；桌面点击表头排序，窄屏选择排序字段及升降序。Token/请求页的模型候选随日期收窄，强度进一步按模型筛选，已选的有效历史值在本期无记录时仍保留并标注。

Skill 页签提供去重总览、每日趋势、来源分布和审计明细；可按日期、名称/简介、来源、观察项筛选并排序，支持近 7 天、近 30 天、本月、全部历史或自定义区间，以及手动导出当前审计快照。趋势图显示数量刻度并可查看逐日精确读数。读取统计来自 `SourceRoot` 下的 `sessions/` 与 `archived_sessions/`，排除可识别的 guardian 和子代理；按会话、轮次与同来源 Skill 去重。可用清单、名称提及和只列路径的命令均不计数。

清单结合 [SkillDeck](https://github.com/SpaceZephyr/skilldeck) 的元数据浏览思路，从当前本地 `SKILL.md` 头部取得名称与可展开简介。支持历史观测、当前目录和目录/历史对照，帮助识别当前有定义但本期未观测、历史曾见但当前限定目录未找到的项目。当前目录不是启用清单或全机安装全集；说明不代表历史版本，缺失或冲突明确标注。目录扫描不算读取次数，使用独立增量缓存，不引入新的服务、后台任务或外部请求。

可按用途候选分类查找 Skill，并将当前有可用说明的项目选入任务组合，生成可检查和复制的口令草稿。命名组合只保存标识和来源到当前浏览器；任务目标与草稿不保存到服务，不自动发送或执行。加载组合时重新检查当前资料，失效或冲突项需要重新选择。优先复用已有流程 Skill，避免另建重复的专家编排。

来源区分个人、工作区、系统、插件和未知。窗口独立于 Token 筛选；整体任务与轮次按并集计算，不将每个 Skill 的人数/轮次相加。观察提示用于人工复核，历史观测列表不代表全部安装清单，空记录不等于从未使用。缓存版本 8 按文件增量复用，读取函数指纹独立于汇总/界面改动；后台维护链路不变。详细识别边界、刷新成本和审计用法见 [Skill 统计口径](docs/skill-read-metrics.md)。

可发布的验证方法见下方“验证”。本机验收记录含真实使用统计，仅保留在本地，不进入仓库。

日期筛选、默认范围、重置、视图保留及中文释义的项目约定见 [筛选与说明展示规范](docs/dashboard-ui-guidelines.md)。当前英文简介提供本地中文释义，保留原文，精确匹配失效时回退原文；没有后台翻译服务。

## 机制使用

“机制使用”页提供长任务状态读取/更新、关键事件读取/更新、代理派发请求与工作区校验请求六类动作的观测轮次、涉及主任务和最近观测。按日期选择，独立于Token/Skill筛选并保留用户选择。指标表示日志中可识别的动作请求，不代表执行成功或机制有效；没有记录不等于没有使用，旧精简历史可能缺少新动作的覆盖。

继续复用本地日志、当前缓存与既有维护入口，不新增后台任务或每任务填报。事件缓存升至v8，仍可严格读取已知v7指纹的旧Token/Skill历史；可读取的源日志按新规则重建，缺失原日志的历史不补造机制事件。识别边界、去重和覆盖说明见[机制观测口径](docs/mechanism-metrics.md)。

同页的“交付效果”沿用日期筛选，单独读取本地交付汇总。前瞻跟踪和历史回看分别展示首交结果、用户纠正、同类复发、用时与 Token 用量。展开“逐日记录与统计口径”可查看待补证日期。尚未首交和结果未知的目标仍保留，缺少汇总时仍可查看六类动作。

## 验证

`Test-Generator.ps1`、`Test-HistoryRetention.ps1`、`Test-NativeRefresh.ps1` 与 `Test-TokenFallback.ps1` 默认成功时只保留临时输出根下最近一次摘要（`latest-result.json` 或 `latest-results.json`），回收本轮合成输入、输出和日志；失败或显式指定 `-KeepArtifacts` 时保留完整运行目录。`-TestOutputRoot` 仍可指定，需要长期保留的结果应另行归位。生成器的元数据样本保持项目内隔离与祖先目录检查，成功后回收；`tests/fixtures/` 基础夹具继续保留。

```powershell
node .\tests\Test-Frontend.cjs
node .\tests\Test-DeliveryView.cjs
powershell -NoProfile -NonInteractive -File .\tests\Test-DeliverySummary.ps1
pwsh -NoProfile -NonInteractive -File .\tests\Test-DeliverySummary.ps1
node .\tests\Test-DshUsage.cjs
node .\tests\Test-SourceView.cjs
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Mechanisms.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Generator.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-TokenAttribution.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-TokenFallback.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-HistoryRetention.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-RefreshPerformance.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Service.ps1 -ServiceHost powershell.exe
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-UiContract.ps1
```

上述生成器、前端和服务测试使用合成数据。可选的 `tests/Test-Browser.cjs` 验收现有回环页面，使用 `--refresh` 时通过页面执行一次真实刷新。详细运行与恢复规则见 [AI-USAGE-DASHBOARD-LOCAL-SERVICE.md](AI-USAGE-DASHBOARD-LOCAL-SERVICE.md)。
