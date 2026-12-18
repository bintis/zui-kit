# PR 7 test record

PR 7：bintis/zui-kit，分支 lane/fl-thumb，head 与 base 提交：未给出。
改动与标题：未给出。

构建与检查：未测（本记录只比较 宿主应用 黑盒检查项）。zui-kit 单元测试：未测。

## 基线与轮次

- main 对照：base3-merged-1214-0226（宿主应用 main 6191d784）；fol1-merged-1214-0248、gld5-merged-1214-0258、mem3-merged-1214-0232（提交号：未给出）。
- 本施工线早期轮次：thm1-merged-1213-2210、thm2-merged-1213-2341、thm3-merged-1214-0135（提交号：未给出）。
- 分支轮次：thm4-merged-1214-0314（宿主应用 lane/fl-thumb 79ded34c 与 main 6191d784 合并；zui-kit 1546988、efcd7de、6be3337、87ef409；zui e4701a1；5 分片，真实 Pi 库，291 s）。
- thm4 汇总：SUMMARY FAIL，pages_opened=16 max_opens_per_page=1 passed=29 failed=10。
- 定时账本轮：无。宿主应用 测试程序不变。
- Review 与合并批准：未给出。

## 比较

本记录比较 scroll_thumb_place（已有的 宿主应用 黑盒检查项）。

| Tool check | main | branch | verdict |
|---|---|---|---|
| Tool check | 4/4 FAIL (scroll_thumb_place) | 1/1 PASS (scroll_thumb_place) | better |

main 四轮：
- base3 FAIL：29 passed, 3 failed（albums: AZ: first frame 6553 us after pressing # &gt; 4120 us）。
- fol1 FAIL：31 passed, 1 failed（artists: AZ: first frame 4666 us after pressing # &gt; 4120 us）。
- gld5 FAIL：29 passed, 3 failed（albums: AZ: rail press frames cpu=4197us gpu=344us exceed 4120 us）。
- mem3 FAIL：31 passed, 1 failed（artists: AZ: first frame 18355 us after pressing # &gt; 4120 us）。

本施工线早期轮次均为 FAIL：
- thm1：29 passed, 3 failed（albums: AZ: first frame 6348 us after pressing # &gt; 4120 us）。
- thm2：29 passed, 3 failed（albums: AZ: rail press frames cpu=5159us gpu=275us exceed 4120 us）。
- thm3：29 passed, 3 failed（albums: AZ: first frame 5232 us after pressing # &gt; 4120 us）。

分支 thm4 为 PASS：32 checks passed（settings: thumb 3 px inside the right edge and clear of other controls）。

### thm4 的其他 FAIL 项

| 检查项 | base3 | fol1 | 无本施工线时也失败 |
|---|---|---|---|
| f_open_budget | FAIL | FAIL | 是 |
| g_scroll_budget | FAIL | FAIL | 是 |
| v9_gold_lines | FAIL | PASS | base3 失败，fol1 不失败（main 上间歇失败） |
| r_route_consistency | PASS | PASS | 否：thm4 的 R1: genres from playlists pixel tile differs at 2432,1664 64x64 只在本轮出现 |
| a_audio_e2e | PASS | PASS | 否：thm4 的 A1-A3 失败只在本轮出现 |
| m_resource_budget | FAIL | FAIL | 是 |
| rest_layout | FAIL | FAIL | 是 |
| g_scroll_storm | FAIL | FAIL | 是 |
| g_grid_min_4k | FAIL | FAIL | 是 |
| g_drag_storm | FAIL | FAIL | 是 |

base3 另有 v_open_stability、b_controls_crawl、scroll_thumb_place 失败；thm4 中 v_open_stability、b_controls_crawl 不失败。

## Worse 项

- r_route_consistency：main base3 与 fol1 PASS，分支 thm4 FAIL。worse。
- a_audio_e2e：main base3 与 fol1 PASS，分支 thm4 FAIL。worse。

两项不在 main-defects.tsv 中。

## 结论

scroll_thumb_place：main 4/4 FAIL，分支 PASS，better。worse 项：r_route_consistency、a_audio_e2e（原因：未测）。
