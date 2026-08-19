#!/bin/sh

TAG="sync_time"
JSON="/var/xnet_modems.json"
LOCK="/tmp/sync_modem_time.lock"

TMP_AT="/tmp/at_test.$$"
TMP_CCLK="/tmp/cclk.$$"

log() {
    logger -t "$TAG" "$1"
}

cleanup() {
    rm -f "$LOCK" "$TMP_AT" "$TMP_CCLK"
}
trap cleanup EXIT

###############################################################################
# 0. Lock Protection
###############################################################################
if [ -f "$LOCK" ]; then
    log "Another instance already running. Exiting."
    exit 0
fi

touch "$LOCK"

log "=== Starting modem time sync script ==="

###############################################################################
# 1. Read AT port from JSON
###############################################################################
CONFIG_AT_PORT=""

if [ -f "$JSON" ]; then
    CONFIG_AT_PORT=$(jsonfilter -i "$JSON" -e '@.*.at' 2>/dev/null | head -n1)
fi

if [ -z "$CONFIG_AT_PORT" ]; then
    log "ERROR: AT port not found anywhere in JSON"
    exit 1
fi

MODEM="/dev/$CONFIG_AT_PORT"
log "Using AT port: $MODEM"

###############################################################################
# 2. Wait until device exists
###############################################################################
WAIT_COUNT=0
while [ ! -c "$MODEM" ]; do
    sleep 2
    WAIT_COUNT=$((WAIT_COUNT + 1))
    [ $WAIT_COUNT -gt 15 ] && log "Device not found. Exiting." && exit 1
done

###############################################################################
# 3. Retry AT until response (Max 15 tries)
###############################################################################
RETRY=0
MAX_RETRY=15

while [ $RETRY -lt $MAX_RETRY ]; do
    log "Probing $MODEM ..."

    : > "$TMP_AT"
    cat "$MODEM" > "$TMP_AT" &
    CATPID=$!

    sleep 1
    echo -e "AT\r" > "$MODEM"
    sleep 1
    kill $CATPID 2>/dev/null

    if grep -q "OK" "$TMP_AT"; then
        log "SUCCESS: AT port responding"
        break
    fi

    RETRY=$((RETRY + 1))
    sleep 2
done

[ $RETRY -ge $MAX_RETRY ] && log "AT probe failed. Exiting." && exit 1

###############################################################################
# 4. Read modem time (CCLK) -
###############################################################################
RAW=""
RETRY=0

while [ -z "$RAW" ] && [ $RETRY -lt $MAX_RETRY ]; do
    log "Querying modem time"

    : > "$TMP_CCLK"
    cat "$MODEM" > "$TMP_CCLK" &
    CATPID=$!

    sleep 1
    echo -e "AT+CCLK?\r" > "$MODEM"
    sleep 2
    kill $CATPID 2>/dev/null

    RAW=$(grep "+CCLK:" "$TMP_CCLK" | head -n1)

    RETRY=$((RETRY + 1))
    [ -z "$RAW" ] && sleep 2
done

[ -z "$RAW" ] && log "Failed to read modem time." && exit 1

log "Raw CCLK response: $RAW"

###############################################################################
# 5. Parse modem time
###############################################################################
TIME_STR=$(echo "$RAW" | grep -o '"[^"]*"' | tr -d '"')

DATE_PART=$(echo "$TIME_STR" | cut -d',' -f1)
TIME_PART=$(echo "$TIME_STR" | cut -d',' -f2)

YY=$(echo "$DATE_PART" | cut -d'/' -f1)
MM=$(echo "$DATE_PART" | cut -d'/' -f2)
DD=$(echo "$DATE_PART" | cut -d'/' -f3)

HH=$(echo "$TIME_PART" | cut -c1-2)
MIN=$(echo "$TIME_PART" | cut -c4-5)
SEC=$(echo "$TIME_PART" | cut -c7-8)

[ "$YY" -ge 80 ] && YEAR=$((1900 + YY)) || YEAR=$((2000 + YY))

UTC_DATE="$YEAR-$MM-$DD $HH:$MIN:$SEC"

###############################################################################
# 6. Timezone offset
###############################################################################
OFFSET_STR=$(echo "$TIME_PART" | grep -o "[+-][0-9]\+$")

if [ -n "$OFFSET_STR" ]; then
    SIGN=${OFFSET_STR:0:1}
    VAL=${OFFSET_STR:1}
    OFFSET_SEC=$((VAL * 15 * 60))
    [ "$SIGN" = "-" ] && OFFSET_SEC=$((-OFFSET_SEC))
else
    OFFSET_SEC=19800
    log "No TZ offset from modem, defaulting to IST"
fi

###############################################################################
# 7. Convert and Compare Time
###############################################################################
EPOCH_UTC=$(date -d "$UTC_DATE" +%s)
EPOCH_LOCAL=$((EPOCH_UTC + OFFSET_SEC))

SYSTEM_EPOCH=$(date +%s)
DIFF=$((EPOCH_LOCAL - SYSTEM_EPOCH))
ABS_DIFF=${DIFF#-}

log "Time difference: ${ABS_DIFF}s"

# Only sync if difference > 60 seconds
if [ "$ABS_DIFF" -lt 60 ]; then
    log "Time already synchronized. Skipping adjustment."
    exit 0
fi

###############################################################################
# 8. Apply system time
###############################################################################
SYS_BEFORE=$(date +"%Y-%m-%d %H:%M:%S")

LOCAL_DATE=$(date -d "@$EPOCH_LOCAL" +"%Y-%m-%d %H:%M:%S")
date -s "$LOCAL_DATE" >/dev/null

SYS_AFTER=$(date +"%Y-%m-%d %H:%M:%S")

DELTA=$(( $(date -d "$SYS_AFTER" +%s) - $(date -d "$SYS_BEFORE" +%s) ))

log "System time before : $SYS_BEFORE"
log "System time after  : $SYS_AFTER"
log "Time adjusted by   : ${DELTA}s"
log "=== Modem time sync script finished ==="
