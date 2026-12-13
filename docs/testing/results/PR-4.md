# PR 4 test record

PR 4：bintis/zui-kit，分支 lane/fl-lyrics，head 6122a38，相对 origin/main 领先 1 个提交。
改动：src/layout/layout.zig，+3 -2。标题：layout: an enabled follow aims again when its view size or its target span changes。

构建与检查：未测（本记录只比较 Ryn 黑盒检查项）。zui-kit 单元测试：未测。

## 基线与轮次

- main 对照：base2-merged-1213-2135（Ryn origin/main f4a89379，zui-kit origin/main 6271237）；mem2-merged-1213-2350 与 gld2-merged-1213-2335（提交号：未给出）。
- 分支轮次：lyr2-merged-1214-0004（Ryn lane/fl-lyrics bab76c0e 与 origin/main 055c745c 合并，zui-kit 6122a38，5 分片，真实 Pi 库，366 s）。
- 限制：lyr2 同时包含本 kit 改动与 Ryn 改动 de05013c、d9ab5933、bab76c0e、b177ab53。本 kit 改动单独未测。
- 定时账本轮 lyr3（Ryn lane/fl-lyrics 含本 kit 改动）：pending。

## 比较

本记录只比较检查项 v8_idle_lyrics。其余检查项：未测。

| Tool check | main | branch | verdict |
|---|---|---|---|
| Tool check | 0/3 FAIL (v8_idle_lyrics) | 1/1 PASS (v8_idle_lyrics) | better |

main 三轮均为 FAIL：now_playing 报 V8（无歌词行标为 active）与 albums/side 报 V5/V8 像素变化。分支轮 lyr2 为 PASS：tail now_playing/bottom 4 行 active_off=0px，albums/side 12 行 active_off=0px。

## 结论

v8_idle_lyrics：main FAIL，分支 PASS，better。本结论依赖 lyr2 中的 Ryn 改动。单独的 kit 改动未测。未出现 worse 项。
