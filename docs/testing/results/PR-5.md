# PR 5 test record

PR 5：bintis/zui-kit，分支 lane/fl-lyrics，head 31acd33。
改动：src/layout/layout.zig，2 行改动，净 0。标题：layout: an enabled follow aims only when the view has a size。
回归来源：zui-kit PR 4（6122a38）。

构建与检查：未测（本记录只比较 宿主应用 黑盒检查项）。zui-kit 单元测试：未测。

## 基线与轮次

- main 对照：base3-merged-1214-0226（宿主应用 origin/main 6191d784，zui-kit origin/main eaa8ab9）；grd3-merged-1214-0149、gld4-merged-1214-0156、grd4-merged-1214-0243（提交号：未给出）。
- 分支轮次：fol1-merged-1214-0248（宿主应用 main 6191d784，zui-kit lane/fl-lyrics 31acd33，5 分片，真实 Pi 库，301 s）。
- fol1 汇总：SUMMARY FAIL，pages_opened=16 max_opens_per_page=1 passed=31 failed=8。
- 定时账本轮：无。宿主应用 测试程序不变。

## 比较

本记录比较 v_open_stability 与 v8_idle_lyrics。其余检查项：未测。

| Tool check | main | branch | verdict |
|---|---|---|---|
| Tool check | 0/4 PASS, 4/4 FAIL (v_open_stability) | 1/1 PASS (v_open_stability) | better |
| v8_idle_lyrics | 3/4 PASS, 1/4 SKIP | 1/1 PASS | equal |

v_open_stability main 四轮均为 FAIL：14 passed, 1 failed，settings: V3: reverse jump step=63 without input（seq=2430、2139、2672、3002）。分支轮 fol1 为 PASS：15 checks passed（settings: frames_checked=2 clean）。
v8_idle_lyrics：main 三轮 PASS（2 checks passed，now_playing/bottom 4 行 active_off=0px ink=13%；albums/side 12 行 active_off=0px ink=7%），grd4 为 SKIP（无找到歌词的曲目）。分支 PASS（now_playing/bottom 3 行 active_off=0px ink=11%；albums/side 12 行 active_off=0px ink=7%）。

## 结论

v_open_stability：main FAIL，分支 PASS，better。v8_idle_lyrics：equal。未出现 worse 项。
