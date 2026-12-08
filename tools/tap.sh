#!/bin/bash
# usage: tap.sh x y name [wait]   (x,y in 2000-wide screenshot coords)
ADB="/c/Program Files/Netease/MuMu/nx_main/adb.exe"
X=$(( $1 * 128 / 100 )); Y=$(( $2 * 128 / 100 ))
"$ADB" -s 127.0.0.1:16384 shell input swipe $X $Y $X $Y 120
"$ADB" -s 127.0.0.1:16384 shell "sleep ${4:-3}"
"$ADB" -s 127.0.0.1:16384 exec-out screencap -p > notes/$3.png
