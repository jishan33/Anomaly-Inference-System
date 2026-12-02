#!/bin/bash
# batch 100 with 20 mins duration broke the vllm server from 2026-12-01 15:37:45 to 2026-12-01 15:53:15
# batch 90 with 20 mins duration broke the vllm server multiple shorter periods
# batch 50 with 20 mins duration from 2026-12-01 17:18:45 to 2026-12-01 17:38:45
# batch 70 with 40 mins duration from 2026-12-02 08:30:15 to 2026-12-02 09:10:15
# batch 90 with 40 mins duration from 2026-12-02 09:38:00 to 2026-12-02 10:18:00
# batch 100 with 40 mins duration from 2026-12-02 10:25:00 to 2026-12-02 11:05:00
# batch 110 with 40 mins duration from 2026-12-02 11:17:00 to 2026-12-02 11:57:00
# batch 130 with 40 mins duration from 2026-12-02 12:05:00 to 2026-12-02 12:08:00 PAUSED
# ADD VLLM_SERVER_DEV_MODE = 1 in the environment variable, pod restarted
# batch 110 with 40 mins duration from 2026-12-02 12:13:00 to 2026-12-02 12:53:00
# batch 130 with 40 mins duration from 2026-12-02 13:47:00 to 2026-12-02 14:27:00
    # vLLM Server went offline between 2026-12-02 14:09:45 and 2026-12-02 14:10:30
# batch 150 with 20 mins duration from 2026-12-02 14:37:00 to 2026-12-02 14:57:00
# batch 150 with 40 mins duration from 2026-12-02 15:35:00 to 2026-12-02 16:05:00
  #server went offline from 2026-12-02 15:39:00 to 2026-12-02 15:41:00, no error logs from server
  #Investigate
# batch 130 with 20 mins duration from 2026-12-02 16:03:00 to 2026-12-02 16:23:00
  #went offline at 2026-12-02 16:05:45 ( due to inactive laptop?? )
# batch 130 with 20 mins duration from 2026-12-02 16:32:00 to 2026-12-02 16:52:00
# batch 150 with 20 mins duration from 2026-12-02 17:00:00 to 2026-12-02 17:20:00
# batch 170 with 20 mins duration from 2026-12-02 17:25:00 to 2026-12-02 17:45:00


BATCH_SIZE=${BATCH_SIZE:-150}
URL=${URL:-http://localhost:80/risk_summary/async}
DURATION=1200
PAUSE_SECONDS=2
END_TIME=$((SECONDS + DURATION))

echo "Running burst load test for $DURATION seconds against $URL"
echo "Launching up to $BATCH_SIZE requests per wave with a ${PAUSE_SECONDS}s pause."

while (( SECONDS < END_TIME )); do
  echo "--> Launching a wave..."
  CREATED_AT=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

  for ((i = 0; i < BATCH_SIZE && SECONDS < END_TIME; i++)); do
    AMOUNT=$((RANDOM % 100 + 1))
    RISK_SCORE=$((RANDOM % 11))

    case $((RANDOM % 3)) in
      0) TYPE="PAYMENT" ;;
      1) TYPE="REFUND" ;;
      2) TYPE="TRANSFER" ;;
    esac

    if (( RISK_SCORE < 2 )); then
      RISK_LABEL="LOW_RISK"
    elif (( RISK_SCORE <= 5 )); then
      RISK_LABEL="POTENTIAL_SCAM"
    else
      RISK_LABEL="HIGH_SCAM_RISK"
    fi

    TRANSACTION_TOKEN="TXN_$(uuidgen | tr -d '-')"
    CUSTOMER_TOKEN="C_$(uuidgen | tr -d '-' | cut -c 1-28)"

    if ((RANDOM % 2 == 0)); then
      IS_NEW_DESTINATION=true
    else
      IS_NEW_DESTINATION=false
    fi

    curl -fsS --max-time 10 \
      -X POST "$URL" \
      -H "Content-Type: application/json" \
      --data-binary "{
        \"customer_token\": \"$CUSTOMER_TOKEN\",
        \"transaction_token\": \"$TRANSACTION_TOKEN\",
        \"amount\": $AMOUNT,
        \"created_at\": \"$CREATED_AT\",
        \"type\": \"$TYPE\",
        \"destination_risk_score\": $RISK_SCORE,
        \"risk_label\": \"$RISK_LABEL\",
        \"is_new_destination\": $IS_NEW_DESTINATION
      }" &
  done

  REMAINING=$((END_TIME - SECONDS))
  if (( REMAINING > PAUSE_SECONDS )); then
    sleep "$PAUSE_SECONDS"
  elif (( REMAINING > 0 )); then
    sleep "$REMAINING"
  fi
done

wait
echo "All HTTP submissions finished."