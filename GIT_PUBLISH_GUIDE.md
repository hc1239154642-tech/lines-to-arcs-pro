# 发布到个人 GitHub（私有仓库）

推荐仓库：`hc1239154642-tech/lines-to-arcs-sketchup`（Private）。当前连接不具备新建仓库接口，需在 GitHub 网页先建立**不带 README 的空私有仓库**。

已经准备好本地 Git 初始提交，可通过提供的 `.bundle` 恢复历史，或直接从 Git-ready ZIP 上传。

## 有 Git 命令行的电脑

从 Git-ready ZIP 解压并进入根目录后：

```powershell
git init -b main
git add -A
git -c user.name="Developer" -c user.email="dev@example.invalid" commit -m "test: LTA-011 P1 Round3 vector geometry boundaries"
git remote add origin https://github.com/hc1239154642-tech/lines-to-arcs-sketchup.git
git push -u origin main
```

也可恢复提供的 Git bundle（含实际已生成的初始提交）：

```powershell
git clone .\lines-to-arcs-sketchup-round3.bundle lines-to-arcs-sketchup
cd lines-to-arcs-sketchup
git remote add origin https://github.com/hc1239154642-tech/lines-to-arcs-sketchup.git
git push -u origin main
```

**重要：** 上传前务必确认你对源码及基线内的全部文件有上传权限；默认保持私有。不要将没有 Windows 实机证明的版本标为 Stable。
