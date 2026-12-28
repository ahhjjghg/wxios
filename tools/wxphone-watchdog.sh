#!/var/jb/usr/bin/sh
# WX手机号助手 看门狗：control=run 时，微信进程不在就自动重新打开微信
export PATH=/var/jb/usr/bin:/var/jb/bin:/usr/bin:/bin:/usr/sbin:/sbin
BASE=/var/jb/var/mobile/Library/WeChatHelper
while true; do
  if [ -f "$BASE/control" ]; then
    CTL=$(cat "$BASE/control" 2>/dev/null)
    if [ "$CTL" = "run" ]; then
      if ! ps -A -o comm | grep -q "WeChat.app/WeChat"; then
        /var/jb/usr/bin/uiopen --bundleid com.tencent.xin >/dev/null 2>&1
        sleep 6
      fi
    fi
  fi
  sleep 2
done
