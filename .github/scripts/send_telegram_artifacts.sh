#!/usr/bin/env bash
set -euo pipefail

platform="$1"
caption_file="$2"

case "$platform" in
  ios)
    first="telegram-assets/MeloX-iOS-unsigned.ipa"
    second="telegram-assets/MeloX-iOS-no-watch-unsigned.ipa"
    ;;
  macos)
    first="telegram-assets/MeloX-macOS-Apple-Silicon.dmg"
    second="telegram-assets/MeloX-macOS-Intel.dmg"
    ;;
  *)
    echo "::error::Unknown artifact platform: $platform" >&2
    exit 1
    ;;
esac

for path in "$first" "$second" "$caption_file"; do
  if [[ ! -f "$path" ]]; then
    echo "::error::Missing Telegram attachment or caption: $path" >&2
    exit 1
  fi
done

telegram_post() {
  local method="$1"
  shift
  curl --fail-with-body --silent --show-error --connect-timeout 15 --max-time 600 \
    --request POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN:?}/$method" \
    --form-string "chat_id=${TELEGRAM_CHAT_ID:?}" "$@"
}

caption="$(< "$caption_file")"
if [[ "$platform" == "ios" ]]; then
  first_message_id="$(telegram_post sendDocument \
    --form "document=@$first;type=application/octet-stream" \
    --form-string "caption=$caption" | jq -er '.result.message_id')"
  telegram_post sendDocument \
    --form "document=@$second;type=application/octet-stream" | jq -er '.result.message_id' > /dev/null
  printf '%s\n' "$first_message_id"
  exit 0
fi

media="$(jq -cn --arg caption "$caption" '[
  {type: "document", media: "attach://first", caption: $caption},
  {type: "document", media: "attach://second"}
]')"

telegram_post sendMediaGroup \
  --form-string "media=$media" \
  --form "first=@$first;type=application/octet-stream" \
  --form "second=@$second;type=application/octet-stream" |
  jq -er '.result[0].message_id'
