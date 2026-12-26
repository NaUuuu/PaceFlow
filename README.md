# PaceFlow

简洁优雅的自用 iOS 跑步记录 App（SwiftUI 原生框架，零第三方依赖）。

## 功能亮点
- **一键开跑**：后台持续记录、每 10 秒自动草稿防丢、长按 1.5 秒防误触结束
- **准确测距**：`CLLocationManager` WGS-84 原始坐标测距滤波 + `CMPedometer` 弱信号兜底；中国苹果地图展示层自动 WGS-84→GCJ-02 纠偏
- **跑/走/停留自动识别**：`CMMotionActivityManager` 硬件识别 + GPS/计步无活动监测，自动分段记录跑步、走路与原地停留数据
- **每公里语音播报**：`.mixWithOthers` 混音绝不压低背景音乐，支持 App 内独立调节播报音量与试听
- **Apple 健康同步**：支持导入里程、时长、卡路里与真实跑步路线，无权限时优雅降级
- **数据对比**：支持今日 vs 昨日、本周 vs 上周、本月 vs 上月对比统计

## 版本发布方式
修改根目录 [VERSION](VERSION) 文件（如 `1.0.1`）后推送到 `main`（或推送 `v1.0.1` Tag），GitHub Actions 将自动编译并发布带版本号的 `.ipa` 到 Release。
