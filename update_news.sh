#!/bin/bash
# ============================================================
# NewsRadar 自動更新（伺服器版）
# 2026-11-26 重寫：原本寫死 /home/tree/...（樹的電腦），改成伺服器路徑
#
# 執行環境：伺服器無 pip/ensurepip → 依賴裝在 /home/node/.openclaw/venvs/news-radar-libs
# 認證：GitHub credential store（repo 外，remote URL 不含 token）
# ============================================================
set -uo pipefail

RADAR_DIR="/home/node/.openclaw/workspace/projects/news-radar"
PYLIBS="/home/node/.openclaw/venvs/news-radar-libs"
LOGFILE="/home/node/.openclaw/workspace/log/news-radar.log"
STATUSFILE="/home/node/.openclaw/workspace/log/news-radar.status"

mkdir -p "$(dirname "$LOGFILE")"
log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOGFILE"; }

cd "$RADAR_DIR" || { log "❌ 目錄不存在：$RADAR_DIR"; exit 1; }

export PYTHONPATH="$PYLIBS:${PYTHONPATH:-}"
export SKIP_TRANSLATION="${SKIP_TRANSLATION:-true}"

log "📡 開始抓取 RSS…"
OUT=$(python3 main.py --cron 2>&1)
echo "$OUT" >> "$LOGFILE"

COUNT=$(echo "$OUT" | grep -oE "取得 [0-9]+ 篇" | grep -oE "[0-9]+" | tail -1)
if [ -z "$COUNT" ] || [ "$COUNT" -lt 1 ]; then
  log "❌ 未取得文章，更新失敗"
  echo "error no-articles $(date -u +%FT%TZ)" > "$STATUSFILE"
  exit 1
fi
log "✅ 取得 $COUNT 篇文章"

# ── 只有 index.html 會變動（output/ 已停用且在 .gitignore）──
#
# 🔴 2026-12-06 修正（網站停更 10 天的真正原因）：
#   舊版是 `git add index.html output/ 2>/dev/null`
#   → output/ 目錄不存在 → git 整條指令失敗（fatal: pathspec did not match）
#   → 連 index.html 都沒被 stage
#   → 接著 `git diff --cached --quiet` 看到空 staged → 誤判「內容無變更」
#   → 不 commit、不 push
#   → 排程每次都 exit 0 → cron 顯示 lastRunStatus=ok → 壞了 10 天無人察覺
#
#   修法：改用 `git add -A`（整個工作區），並用「工作區 vs HEAD」判斷有沒有變更，
#         不再依賴 staged 區（staged 區在 git add 失敗時會是空 → 必然誤判）。
#   .gitignore 已排除 output/、venv/、憑證、log → git add -A 安全。
git add -A 2>/dev/null

if git diff --quiet HEAD -- . ; then
  log "ℹ️ 內容無變更，不產生 commit"
  echo "ok $COUNT nochange $(date -u +%FT%TZ)" > "$STATUSFILE"
  exit 0
fi

if [ -z "$(git diff --cached --name-only)" ]; then
  # ⚠️ 有變更但沒 stage 成功 → 必須報錯，不能靜默當作「無變更」
  log "❌ 工作區有變更但 git add 未 stage 任何檔案 → 中止"
  echo "error stage-failed $(date -u +%FT%TZ)" > "$STATUSFILE"
  exit 1
fi

git commit -q -m "Auto update: $(date '+%Y-%m-%d %H:%M')" || { log "❌ commit 失敗"; exit 1; }

# ── 推送（credential store 自動供應憑證）──
if git push origin main 2>&1 | tee -a "$LOGFILE"; then
  SHA=$(git rev-parse --short HEAD)
  log "✅ 已推送：$SHA"
  echo "ok $COUNT $SHA $(date -u +%FT%TZ)" > "$STATUSFILE"
else
  log "❌ push 失敗"
  echo "error push-failed $(date -u +%FT%TZ)" > "$STATUSFILE"
  exit 1
fi
