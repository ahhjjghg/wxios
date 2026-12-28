【0、你这台机器（看截图）】
   iPhone X · iOS 16.0 (20A362) · 64GB
   → 越狱工具：palera1n（iPhone X 是 checkm8 芯片，palera1n 支持 iOS 15~17）
     · checkra1n 只到 iOS 14，unc0ver 只到 iOS 14.8，都用不了；
     · 你桌面的 Impactor 是“装 ipa”的，palera1n 用不到它；
     · palera1n 要在 Linux / macOS 上跑（Windows 用 WSL 或做个 Ubuntu U 盘启动）。
   → palera1n 越狱后是“无根（rootless）”：插件装在 /var/jb 下，本工程 Makefile 已加 THEOS_PACKAGE_SCHEME=rootless；
     号码文件放这两个位置之一都行：
        /var/jb/var/mobile/Library/WeChatHelper/numbers.txt   （推荐，无根）
        /var/mobile/Library/WeChatHelper/numbers.txt

苹果越狱版 · WX手机号助手（越狱插件，.deb）
================================================

这个文件夹是一个 Theos 越狱插件工程（Tweak.x），把安卓版那套逻辑搬到越狱 iPhone 上：
  打开微信 → 悬浮小窗点「启动」 → 读号码文件 → 填手机号 → 下一步 → 同意并继续
  → 用短信验证码登录 → 获取验证码 → 我不会 → 等通过 → 确认手机号码点取消
  → 同一个号一直重复 → 提示操作频繁 → 关弹窗 → 下一个号 → 全部跑完从头循环

【一、前提】
1) iPhone 要越狱成功（你的机器是 iPhone X，属于 checkm8 机型）：
   - iOS 12 ~ 14：checkra1n
   - iOS 15 ~ 16.x：palera1n / Dopamine（看版本）
   - iOS 17/18：iPhone X 只能用 palera1n（受限）
   越狱完桌面会出现 Cydia / Sileo。
2) 装了越狱环境后，才能装这个 deb。

【二、编译成 deb（我这边是 Windows，编不了 iOS 包，二选一）】
方法 A：GitHub 自动编（不用电脑装环境）
  1. 注册/登录 github.com → New repository（私有也行）
  2. 把本文件夹里的全部内容（包括 .github 文件夹、Makefile、control、Tweak.x）上传
  3. 仓库页 → Actions → Build deb → Run workflow
  4. 跑完点进那次运行 → Artifacts → 下载 deb 压缩包 → 解压得到 .deb
方法 B：Mac 上装 Theos（theos.dev 有说明）：
  cd 本文件夹 → make package FINALPACKAGE=1 → packages/ 里就是 .deb

【三、安装】
把 .deb 传到手机（Filza / 爱思 / 隔空投送都行）→ 用 Filza 点它安装（或 Sileo 本地安装）→ 重新打开微信。

【四、放号码】
用 Filza 新建文件夹：/var/mobile/Library/WeChatHelper/
把 numbers.txt 放进去，一行一个手机号（# 开头的行忽略）。

【五、使用】
1. 手机先手动把微信退到「手机号登录」页（或欢迎页）
2. 打开微信，插件会在左上角出现一个黑色小窗：状态 + 「启动」按钮
3. 点「启动」→ 开始自动跑；再点「停止」→ 停
4. 出现「操作频繁」→ 自动关提示并换下一个号；全部号码跑完 → 从第 1 个重新开始

【六、说明与限制（如实说）】
- 这是盲写的源码：我这边没有 Mac/Theos/越狱真机，**没编译过、没在真机跑过**。
- 越狱插件是注入到微信进程里跑的：靠遍历 UIView 的标题/占位文字找按钮，用
  UIControl 的 sendActionsForControlEvents / accessibilityActivate 来点。
  如果微信某些按钮不是 UIControl（自绘），点击可能不生效——需要真机调。
- 只支持「越狱」环境；iOS 17+ 基本没戏。
- 第一步先在 GitHub Actions 编一次：如果编译报错，把报错贴给我，我改。
