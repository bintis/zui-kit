# PR 6 test record

PR 6：bintis/zui-kit，分支 lane/fl-gold，head 0918e2b（另有 d3543b2）。
改动：src/app.zig、src/text/layout.zig、src/text/lines.zig，+66 -97，净 -31。标题：text: keep shaped runs and redo only line breaks on a width change。

构建与检查：未测（本记录只比较 宿主应用 黑盒检查项）。zui-kit 单元测试：未测。

## 基线与轮次

- main 对照：base3-merged-1214-0226（宿主应用 main 6191d784，zui-kit main）；mem3-merged-1214-0232、grd4-merged-1214-0243、fol1-merged-1214-0248（提交号：未给出）。
- 本施工线早期轮次：gold1-merged-1213-2103、gld2-merged-1213-2335、gld4-merged-1214-0156（提交号：未给出）。
- 分支轮次：gld5-merged-1214-0258（宿主应用 lane/fl-gold 与 main 合并，zui-kit lane/fl-gold 0918e2b，5 分片，真实 Pi 库，381 s）。
- gld5 汇总：SUMMARY FAIL，pages_opened=16 max_opens_per_page=1 passed=29 failed=10。
- 定时账本轮：无。宿主应用 测试程序不变。

## 比较

本记录比较 v9_gold_lines。其余检查项只列 gld5 的 FAIL 项。

| Tool check | main | branch | verdict |
|---|---|---|---|
| Tool check | 3/4 FAIL, 1/4 PASS (v9_gold_lines) | 1/1 PASS (v9_gold_lines) | better |

main 四轮：base3 FAIL（V9: bottom+expanded --right--> hover gold 0% < 50%）；mem3 FAIL（V9: divider frame cpu=4188us gpu=301us exceeds 4120 us）；grd4 FAIL（V9: divider frame cpu=4482us gpu=266us exceeds 4120 us）；fol1 PASS（1 checks passed，V9/D7: 8 steps + drag 80px + restart persisted (bottom+expanded, x=528)）。
本施工线早期轮次均为 FAIL：gold1（cpu=5437us gpu=334us）、gld2（cpu=4740us gpu=283us）、gld4（cpu=4613us gpu=385us），均超过 4120 us。
分支 gld5 为 PASS：1 checks passed，V9/D7: 8 steps + drag 80px + restart persisted (bottom+expanded, x=528)。
fol1 的 PASS 来自没有本施工线的 main，所以 v9_gold_lines 在 main 上也可通过。该检查项在 main 上不稳定，gld5 的 PASS 不能单独证明本 PR 的效果。

### gld5 的其他 FAIL 项

| 检查项 | base3 | fol1 | 无本施工线时也失败 |
|---|---|---|---|
| f_open_budget | FAIL | FAIL | 是 |
| g_scroll_budget | FAIL | FAIL | 是 |
| b_controls_crawl | FAIL | PASS | base3 失败，fol1 不失败（其他施工线的轮次中也失败） |
| r_route_consistency | PASS | PASS | 否：gld5 的 R1: genres from playlists pixel tile differs at 3008,1536 64x64 只在本轮出现；多个旧轮次也有 R1 像素块差异 |
| m_resource_budget | FAIL | FAIL | 是 |
| rest_layout | FAIL | FAIL | 是 |
| scroll_thumb_place | FAIL | FAIL | 是 |
| g_scroll_storm | FAIL | FAIL | 是 |
| g_grid_min_4k | FAIL | FAIL | 是 |
| g_drag_storm | FAIL | FAIL | 是 |

base3 另有 v_open_stability、v9_gold_lines 失败，gld5 中二者均不失败。

## 结论

v9_gold_lines：main 3/4 FAIL，分支 PASS，better。未出现 worse 项。r_route_consistency 只在 gld5 失败，原因：未测。
