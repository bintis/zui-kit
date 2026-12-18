# PR 8 test record

PR 8：bintis/zui-kit，分支 lane/fl-idle，head cd82578，base 提交：未给出。
标题：settle no longer marks a frame stale while ahead text waits; rest step 3 asks a frame only for wanted fonts。工作树中 cd82578 的提交标题是 "app: ahead text at rest shapes in a paint frame, not in a whole recompose"（src/app.zig，+3 -3）。
改动：净行 0，函数 0。修复 d25_idle（空闲时在 tracks 和 artists 页出现整窗 present 3840x2160）。

构建与检查：未测（本记录只比较 宿主应用 黑盒检查项）。zui-kit 单元测试：未测。

## 基线与轮次

- main 对照：rst1-merged-1214-0532（宿主应用 main 045f27e3，27 passed 11 failed）。
- 分支轮次：cmb2-merged-1214-1147（宿主应用 main 97684dde 加 lane fl-mem、fl-drag、fl-loc、fl-thumb、fl-idle、fl-scroll、fl-open、fl-grid 合并，30 passed 9 failed）。
- 定时账本轮：无。宿主应用 测试程序不变。
- Review 与合并批准：未给出。

## 比较

| Tool check | main | branch | verdict |
|---|---|---|---|
| Tool check | d25_idle | main FAIL (rst1: 8 passed 2 failed, 1 unexpected WM damage frame) | branch PASS (cmb2: 10 checks) | better |

d25_idle：rst1 在 tracks 和 artists 各有 1 个意外 WM damage 帧（damage_area=8294400）。cmb2 为 10 checks passed（queue: frames=0 cpu=0.03% wall=2000ms）。

### 其他检查项（rst1 对 cmb2）

| 检查项 | main rst1 | branch cmb2 | verdict |
|---|---|---|---|
| v8_idle_lyrics | SKIP | PASS (2 checks) | better |
| p_locate | FAIL (5 passed, 1 failed) | PASS (7 checks) | better |
| b_controls_crawl | FAIL (8 passed, 2 failed) | PASS (10 checks) | better |
| v9_gold_lines | FAIL (0 passed, 1 failed) | PASS (1 checks) | better |
| r_route_consistency | PASS (5 checks) | FAIL (4 passed, 1 failed: R1 genres from playlists pixel tile differs at 3008,1536 64x64) | worse |
| rest_layout | PASS (16 checks) | FAIL (15 passed, 1 failed: tracks ROW-COVER square corner at 676,352 72x72) | worse |

其余检查项两轮结果相同（f_open_budget、g_scroll_budget、m_resource_budget、scroll_thumb_place、g_scroll_storm、g_grid_min_4k、g_drag_storm 均 FAIL）。

## Worse 项

- r_route_consistency：worse。不在 main-defects.tsv 中。
- rest_layout：worse。不在 main-defects.tsv 中。

## 结论

d25_idle：main FAIL，分支 PASS，better。worse 项：r_route_consistency、rest_layout。cmb2 是合并了 8 条施工线的轮次，不能单独证明本 PR 引起这两项。
