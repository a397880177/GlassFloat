# Windows 电脑编译 IPA → 巨魔安装（完整教程）

不用装 Mac。用 GitHub 的免费云端 Mac 编译，你在 Windows 浏览器里操作即可。全程约 10 分钟。

## 原理

把源码传到 GitHub → GitHub 用云端的 Mac 帮你编译成 IPA → 你下载 IPA → 用巨魔安装到 iPhone。

---

## 第一步：注册 GitHub（已有账号可跳过）

1. 打开 https://github.com ，点右上角 **Sign up** 注册。
2. 邮箱验证完成后登录。

## 第二步：创建仓库并上传源码

1. 点右上角 **+** → **New repository**。
2. Repository name 填 `GlassFloat`（随便填也行）。
3. 选 **Public**（私有仓库也能用 Actions，但 Public 最简单）。
4. **不要**勾选 "Initialize this repository with a README"，点 **Create repository**。
5. 在仓库页面点 **uploading an existing file**（添加文件的链接）。
6. 把 `GlassFloat-源码.zip` 用压缩软件解压，得到 `GlassFloat` 文件夹。
   
   ⚠️ **重要**：GitHub 网页上传不支持整个文件夹拖拽，需要进入文件夹一层层上传，或者用下面的方法：

   **推荐做法——用 Git 命令上传（一次搞定）：**
   - 在 Windows 安装 Git：https://git-scm.com/download/win （一路下一步）
   - 在桌面右键 → **Git Bash Here**
   - 依次执行（把路径换成你解压后的实际路径）：
     ```bash
     cd /c/Users/你的用户名/Desktop/GlassFloat
     git init
     git add .
     git commit -m "first"
     git branch -M main
     git remote add origin https://github.com/你的用户名/GlassFloat.git
     git push -u origin main
     ```
   - 中途会弹窗要你登录 GitHub，点 Sign in with browser 登录即可。
   - 注意：`.github` 是隐藏文件夹，`git add .` 会把它一起提交，没问题。

## 第三步：触发云端编译

1. 上传完成后，刷新仓库页面，点顶部的 **Actions** 标签。
2. 左侧找到 **编译悬浮贴纸 IPA**，点它。
3. 右侧点 **Run workflow** 按钮 → 再点绿色的 **Run workflow**。
4. 这时会开始编译，点进去能看到进度（转圈）。首次可能要等 3-8 分钟。
5. 编译成功后，在这个运行记录的页面往下拉，找到 **Artifacts** 区域的 **GlassFloat-IPA**，点它下载（会得到 `GlassFloat-IPA.zip`）。
6. 解压这个 zip，里面就是 `GlassFloat.ipa`。

> ❌ 如果编译失败（红色 ✗），点进去看 Error 日志，把报错内容发给我，我来修。

## 第四步：把 IPA 传到 iPhone 并安装

1. 把 `GlassFloat.ipa` 传到手机，任选一种：
   - 用微信/QQ 发给自己，在手机上保存；
   - 用数据线 + iTunes（爱思助手）传；
   - 用 AirDrop（如果有 Mac）。
2. 在 iPhone 上打开 **巨魔（TrollStore）** App。
3. 点底部 **Settings** → **Install Persistence Helper**（确保巨魔有持久权限；如果已装过可跳过）。
4. 回到巨魔主界面，点右上角的 **+** 或直接把 IPA 文件用"分享"→"用 TrollStore 打开"。
5. 巨魔会自动假签名并安装。安装成功后桌面出现 **GlassFloat** 图标。

## 第五步：使用

打开 App 就能用：
- 编辑 3 张贴纸的内容；
- 打开开关显示 App 内 3 个独立浮窗；
- 点「启动画中画悬浮」后回主屏幕，3 张贴纸合并浮在最上层。

> 提醒：因为只有巨魔、没有越狱，跨 App 悬浮只能用画中画（3 张合并在一个小窗里），做不到真正的透明贴纸。想要真·透明悬浮窗，还是得完整越狱 + tweak（之前的 TrollStickers 项目）。

---

## 常见问题

**Q：Actions 页面没有 "编译悬浮贴纸 IPA" 这个选项？**
说明 `.github/workflows/build.yml` 没上传成功。确认解压后的 `GlassFloat/.github/workflows/build.yml` 存在，并且推到 GitHub 了。用 Git 命令上传最稳妥。

**Q：编译报 `CODE_SIGNING` 相关错误？**
把日志发我，我来调整 workflow。

**Q：巨魔安装时提示 "Failed to install"？**
确认 IPA 是通过上面 workflow 用 `ldid -S` 假签名的；确认巨魔版本支持你的 iOS 15.8。

**Q：免费 GitHub 账号能编译吗？**
能。Public 仓库的 Actions 完全免费，每月有免费额度，编译几次绰绰有余。
