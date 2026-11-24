# R8.2 独立人工交叉点选择——开发/测试复盘

**Lines To Arcs 3.0.0-beta.12-r8-test.2｜TEST ONLY**

## 从第一性原则看必须满足的结论

1. 视觉交叉不必然代表 3D 实体连接。所有关系统一使用本轮编号（J0001…），不能猜测。
2. “保持独立”是明确决定；“请求连接”只能记录，R8.2 不改动实体层几何，CONNECT 提交必须拒绝。
3. 几何一旦改变，原交点编号不再可信。预览自动撤销旧决策，要求重新审核，不能把旧编号映射到新交点。
4. 提交前对所选路径的相应问题逐项校核，错选或悬空依赖必须拒绝；诊断 JSON 不能携带源路径或坐标。
5. R8.2 与 R8.1 的 SketchUp 插件安装路径独立、源码逐文件哈希回读及可重复打包。

## 三轮实际 CI 记录

- [45308472058](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45308472058) FAIL：新测试类继承 R8.1 测试类，混用了端点间隙与交叉点用例，3 个断言误失败；属于测试夹具继承错误，不是算法复现缺陷。
- [45308662505](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45308662505) FAIL：单纯将类改为 Minitest 后尝试对不属于原类的实例 bind 原 setup，Ruby 拒绝。修正为 R8.2 独立 setup。
- [45308828853](https://github.com/hc1239154642-tech/lines-to-arcs-pro/actions/runs/45308828853) **PASS**：Python / Ruby / Mock 全回归通过，独立 RBZ 构建、manifest、SHA-256 回读及确定性通过。

## 发布门槛

代码与 CI：通过。Windows SketchUp 2026 真机：NOT_RUN。原生 Vertex 实体连接：R8.2 未实现（R8.3 任务）。独立第二审查者：NOT_RUN。不能标 Stable；保持 PR #4 Draft。
