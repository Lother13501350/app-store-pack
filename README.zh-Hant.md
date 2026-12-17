# app-store-pack

[English](README.md) · **繁體中文**

[![CI](https://github.com/Lother13501350/app-store-pack/actions/workflows/ci.yml/badge.svg)](https://github.com/Lother13501350/app-store-pack/actions/workflows/ci.yml)
[![End to end](https://github.com/Lother13501350/app-store-pack/actions/workflows/e2e.yml/badge.svg)](https://github.com/Lother13501350/app-store-pack/actions/workflows/e2e.yml)
[![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

在你的 App 專案裡打 `/debut`。iPhone 會自己操作你的 App 並錄下畫面，然後你會拿到一套設計過的 App Store 截圖和預覽影片，App 支援的語言都有，放在同一個資料夾，可以直接上傳。

![終端機裡打了 /debut，接著一個記帳 App 自己動了起來，最後它的 App Store 截圖和影片出現在輸出下方。](docs/debut.webp)

<sub>範例 App 實際跑一次的過程，剪掉了等待的時間。輸出有縮短，畫面錄自模擬器。</sub>

這是給 Claude Code 用的 [Agent Skill](https://agentskills.io)，裡面有兩樣東西：寫給 AI 看的做法，以及一個用 Swift 寫的小工具 `asp`，負責 AI 自己做不到的事。AI 想點子、設計版面；工具操作手機、錄影、輸出檔案、檢查規格。

> **0.1.0 是第一個正式版本。** 到 1.0 之前，指令和檔案格式可能隨版本改變，[更新紀錄](CHANGELOG.md)（英文）會寫明。

## 快速開始

你需要：macOS 14 以上的 Mac、Xcode 26 以上、[Claude Code](https://code.claude.com)，以及下面其中一種來錄影：

- **iPhone**：iOS 17 以上，裝好你的 App，而且 Xcode 已登入你的開發者團隊。這是預設方式。
- **模擬器**：手邊沒有 iPhone 時用，不需要簽署。相機這類要用到硬體的功能錄不到。

其他什麼都不用裝，不需要 Node、Python 或 ffmpeg。

**1. 安裝**，只要做一次：

```sh
git clone https://github.com/Lother13501350/app-store-pack ~/.app-store-pack
mkdir -p ~/.claude/skills
ln -sfn ~/.app-store-pack/skills/debut ~/.claude/skills/debut
```

**2. 準備 iPhone。** 用 USB 接上 Mac、解鎖，並打開勿擾模式。用模擬器的話，跳過這一步。

**3. 開始。** 在你的 App 專案裡打開 Claude Code，輸入：

```
/debut
```

它會先看你的 App 支援哪些語言，再跟你確認。你也可以直接指定語言，或只做其中一部分：

```
/debut en-US zh-Hant
/debut 只做截圖，要日文
/debut 用模擬器錄
```

第一次執行會先編譯工具，大約一分鐘。

## 完整流程

它會停下來等你確認兩次，就是下面粗體的那兩步。其他的會自己做完，除非有事需要你處理。你回答之後，Claude Code 可能會再問一次能不能執行 `asp`，同意並選擇不再詢問就好。

| | 它做什麼 | 你做什麼 | 產生的檔案 |
|---|---|---|---|
| **1. 檢查** | 檢查 Xcode、簽署、iPhone 或模擬器，以及硬碟空間。 | 處理標著 `FIX` 的項目，例如打開開發者模式。 | |
| **2. 內容** | 如果 App 需要登入，或打開來是空的，會提議加一個[示範模式](#先準備好你的-app)。 | 同意要放哪些內容。 | App 裡的一個啟動參數 |
| **3. 腳本** | 讀懂 App 的畫面，寫下使用者會做的每一步。 | | `flows/` |
| **4. 錄影** | 在你的 iPhone 或模擬器上照腳本操作，每種語言一次，同時錄下畫面。 | 用 iPhone 的話，第一次要輸入密碼，錄影時不要碰手機。 | `takes/` |
| **5. 點子** | 找出只有你的 App 才有的東西，圍繞它寫出大約五個賣點。 | **確認點子和文案。** | |
| **6. 截圖** | 專門為你的 App 設計版面，輸出每種語言，6.9 吋和 6.3 吋 iPhone 各一套。每張都會看過，修正被切掉、重疊或太小的字。 | | `screenshots/` `out/` |
| **7. 分鏡** | 挑一件使用者會完成的事，列出畫面和字幕。 | **確認分鏡。** | |
| **8. 影片** | 從錄影剪出 15 到 30 秒，加上字幕、聲音和封面。 | 看一遍。 | `previews/` `out/` |
| **9. 審查** | 對照 Apple 公布的規格檢查每個檔案，再逐條看過審查人員會看的地方。 | 決定要不要改它找到的問題。 | |
| **10. 打包** | 全部放進同一個資料夾。 | 打開 `index.html` 看過，然後上傳。 | `pack/` |

它不會替你送審，也不會上傳任何東西給 Apple。

時間可以參考範例 App：兩種語言，錄影和版面都已經有了，剩下的部分 AI 花了大約七分鐘。從零開始設計會更久。

## 你會拿到什麼

![範例 App 的五張 App Store 截圖，每一張都圍繞著它的收據設計構圖](docs/crumb.png)

```
AppStorePack/pack/
  index.html                 全部放在同一頁，方便檢查
  UPLOAD.md                  怎麼上傳，封面要選第幾秒
  screenshots/<語言>/         兩種 iPhone 尺寸，依順序命名
  app_previews/<語言>/        影片
  metadata/<語言>/            商店文字，如果你有準備
```

這裡沒有模板。漸層背景放一支手機、上面一行字，大家的上架圖都長這樣。所以它會要求 AI 從你的 App 自己的顏色和形狀開始想。範例 App 會把花費印成收據，所以它的整套截圖就是一張長長的收據。

原始檔都留在 `AppStorePack/` 裡，是一個網頁，加上每種語言的文字檔。改一行字或一個顏色，或叫 AI 改，所有語言都會重新輸出。

## 先準備好你的 App

打開就有東西可以看的 App，什麼都不用準備。其他的需要一個**示範模式**，也就是一個啟動參數，讓 App 裝滿編出來的資料。

| 你的 App | 示範模式要換掉什麼 |
|---|---|
| 打開來是空的 | 存檔，換成一個月份看起來很真實的紀錄 |
| 需要登入 | 登入的使用者，換成一個不存在的人 |
| 資料來自伺服器 | 伺服器的回應，換成存在 App 裡的 |
| 要等 AI 回答 | AI 的答案，換成事先寫好的 |

假的只有輸入的資料，畫面上的一切還是由你的 App 自己畫出來的。

```swift
#if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-demo") {
        store = .demo()  // 編出來的資料，而且什麼都不會存下來
    }
#endif
```

AI 會先提議，把內容給你看過，才會動你的程式。[範例 App 的示範模式](examples/Crumb/Crumb/Demo.swift)大約二十行。

另外，幫按鈕加上 `accessibilityIdentifier` 會很有幫助，這樣換了語言，腳本還是找得到它們。

## 不透過 AI 使用

AI 執行的每個指令，你都可以自己執行。在你的 App 專案裡：

```sh
alias asp=~/.app-store-pack/skills/debut/scripts/asp
```

| 指令 | 做什麼 |
|---|---|
| `asp doctor` | 檢查 Mac 和接上的手機準備好了沒 |
| `asp inspect <bundle id>` | 打開 App，列出畫面上有什麼 |
| `asp shoot <flow.json> --locale en-US` | 照腳本操作 App，同時錄影 |
| `asp render` | 把版面輸出成截圖，每種語言都有；用 `--size iphone-6.9,ipad-13` 選尺寸 |
| `asp preview` | 剪出預覽影片，每種語言 |
| `asp check <資料夾或檔案>` | 對照 Apple 的規格檢查檔案 |
| `asp pack` | 全部放進同一個資料夾 |
| `asp specs --live` | 把它知道的尺寸跟 Apple 的網頁比對 |

`doctor`、`inspect`、`shoot` 預設用接上的 iPhone。加上 `--simulator "iPhone 17"` 就會改用模擬器。

App Store Connect 退了你的檔案卻沒說原因時，單獨用 `asp check` 就很方便。[操作腳本](skills/debut/references/flows.md)、[截圖](skills/debut/references/screenshots.md)和[影片](skills/debut/references/previews.md)的寫法，跟 AI 讀的是同一份文件（英文）。

## 跟 fastlane 的關係

兩個可以一起用。fastlane 的 `snapshot` 靠你自己寫的 UI 測試拍下原始截圖，`frameit` 再幫它套上手機外框和標題。這個工具會幫你寫操作步驟、設計圖片，還會剪影片。打包好的資料夾照著 fastlane `deliver` 的格式排列，要貼的設定寫在 `UPLOAD.md` 裡。

## 卡住的時候

| 看到的訊息 | 怎麼辦 |
|---|---|
| `Timed out while enabling automation mode` | iPhone 在等你輸入密碼。解鎖後再跑一次，跳出來時輸入。 |
| `a notification covered the screen` | 打開勿擾模式，再跑一次。 |
| `a picture in picture video is over the app` | 關掉子母畫面的影片，收到螢幕邊邊的也要關。 |
| `stopped answering after step …` | 連線斷了，改用 USB 線。 |
| `No iPhone or iPad is connected` | 接上手機，或改打 `/debut 用模擬器錄`。 |
| `no development team` | 到 Xcode → Settings → Accounts 登入。 |
| 找不到 `/debut` | 確認 `~/.claude/skills/debut/SKILL.md` 存在，再重開 Claude Code。 |

## 還沒試過的

- **用 `/debut` 一次從零做到完。** 每一步都用範例 App 跑過，錄影也在真的 iPhone 上跑過，但還沒有在沒有現成錄影和版面的情況下，一口氣跑完全部。
- **iPad。** 有要求才會做它的截圖，還沒有人用真的 iPad 錄過。
- **用 fastlane 上傳。** 資料夾照著 fastlane 的文件排列，但還沒有真的上傳過。
- **其他 AI 工具。** 格式是公開的標準，但只在 Claude Code 裡跑過。
- **別人的 App 從頭跑到尾。** 如果你的卡住了，請[開一個 issue](https://github.com/Lother13501350/app-store-pack/issues)。

## 更新、移除，或改用外掛安裝

```sh
git -C ~/.app-store-pack pull                                       # 更新
rm ~/.claude/skills/debut && rm -rf ~/.app-store-pack               # 移除
rm -rf ~/Library/Caches/app-store-pack                              # 一起清掉編譯過的檔案
```

也可以裝成 Claude Code 的外掛，這時指令前面會多出外掛的名字：`/app-store-pack:debut`。

```
/plugin marketplace add Lother13501350/app-store-pack
/plugin install app-store-pack@app-store-pack
```

## 範例

[`examples/Crumb`](examples/Crumb) 是一個小小的記帳 App，裡面有這個 skill 會留下的所有東西：示範模式、兩份操作腳本、截圖和字幕的版面，以及影片的剪接設定。它的畫面是每次修改 skill 時，由[自動測試](.github/workflows/e2e.yml)在模擬器上錄的。

## 一起開發

請看 [CONTRIBUTING.md](CONTRIBUTING.md)。安全性問題請照 [SECURITY.md](SECURITY.md) 回報。

## 授權

[MIT](LICENSE)
