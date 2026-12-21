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
# batch 170 with 20 mins duration from 2026-12-02 17:51:00 to 2026-12-02 18:11:00
# batch 190 with 20 mins duration from 2026-12-02 18:15:00 to 2026-12-02 18:35:00
# batch 190 with 20 mins duration from 2026-12-02 18:37:00 to 2026-12-02 18:55:00

# batch 210 with 20 mins duration from 2026-12-03 08:57:00 to 2026-12-03 09:17:00
# batch 230 with 20 mins duration from 2026-12-03 09:35:00 to 2026-12-03 09:55:00
# batch 250 with 20 mins duration from 2026-12-03 10:25:00 to 2026-12-03 10:45:00
    #broke from 2026-12-03 10:36:45 to 2026-12-03 10:38:15,
    # (KV cache usage, scrape health, engine sleep state went blank for this period of time), including CPU temp, power watt, and etc
    # vllm client success rate went down to 14% and the batched request rate spiked from 3.16 req/s to 8.91 req/s
    # vllm waiting queue depth had two spikes 10 and 11 due to capacity, 2026-12-03 10:33:15 and 2026-12-03 10:40:15
    # WHY vLLM SERVER return 404 during the failure period ?
      # {"timestamp": "2026-12-02T23:36:43.847086+00:00", "level": "INFO", "logger": "httpx2", "message":
      # "HTTP Request: POST https://82xww970u3jmm1-8000.proxy.runpod.net/v1/chat/completions/batch \"HTTP/1.1 404 Not Found\""}
      # Both vllm_runpod and vllm-gpu-runpod jobs scrapping metric went down,
    # Summary:
    # “A brief interval of HTTP 404 responses coincided with failures scraping both RunPod targets.
    # Service recovered automatically; the root cause remains unconfirmed.”


# batch 240 with 20 mins duration from 2026-12-03 11:17:00 to 2026-12-03 11:37:00

# batch 250 with 40 mins duration from 2026-12-03 11:50:00 to 2026-12-03 12:30:00
# batch 270 with 40 mins duration from 2026-12-03 13:50:00 to 2026-12-03 14:10:00
# batch 290 with 20 mins duration from 2026-12-03 14:23:00 to 2026-12-03 14:43:00
# batch 500 with 20 mins duration from 2026-12-03 14:48:00 to 2026-12-03 15:08:00
# batch 700 with 20 mins duration from 2026-12-03 15:19:00 to 2026-12-03 15:39:00
# batch 1000 with 20 mins duration from 2026-12-03 15:45:00 to 2026-12-03 16:05:00
# batch 1500 with 20 mins duration from 2026-12-03 16:18:00 to 2026-12-03 16:38:00
# batch 2000 with 20 mins duration from 2026-12-03 17:05:00 to 2026-12-03 17:25:00

# batch 2000 with 20 mins duration from 2026-12-04 09:18:30 to 2026-12-04 09:38:30
# batch 3000 with 20 mins duration from 2026-12-04 09:50:30 to 2026-12-04 10:10:30
# batch 4000 with 20 mins duration from 2026-12-04 10:15:00 to 2026-12-04 10:35:00 (Laptop went flat affecting the performance)

# batch 4000 with 20 mins duration from 2026-12-04 11:03:00 to 2026-12-04 11:23:00

# Increase Batch size , added       (1000, BatchConfig(512, 0.10)), (600, BatchConfig(256, 0.10)), (400, BatchConfig(128, 0.10)),
# batch 4000 with 20 mins duration from 2026-12-04 13:43:00 to 2026-12-04 14:03:00

# Add Latency Buckets Seconds, record up to 120 seconds.
# batch 4000 with 20 mins duration from 2026-12-04 14:15:00 to 2026-12-04 14:35:00

# batch 3000 with 20 mins duration from 2026-12-04 14:51:00 to 2026-12-04 15:11:00

# batch 2000 with 20 mins duration from 2026-12-04 16:03:00 to 2026-12-04 16:23:00

# Update RATIO_THRESHOLDS:
# From  List[Tuple[int, float]] = [
       #     (170, 0.0),
       #    (150, 0.2),
       #    (130, 0.4),
       #    (100, 0.6),
       #    (80, 0.8),
# To
# List[Tuple[int, float]] = [
         #    (2000, 0.1),
         #    (1000, 0.2),
         #    (800, 0.3),
         #    (600, 0.5),
         #    (300, 0.6),
         #    (100, 0.8),
         #    (0, 1.0)
         #]
# Suspecting this threshold ratio is the main reason why the initial 5 mins of request API rate is low as 0.9 req/s and later increased to 2 req/s
# Also the initial 5 mins the Free Queue Wait P95 was 59s and later drop to 7s.
# batch 3000 with 20 mins duration from 2026-12-04 16:30:00 to 2026-12-04 16:50:00


# update the batch config From
# List[Tuple[int, float]] = [
         #    (2000, 0.1),
         #    (1000, 0.2),
         #    (800, 0.3),
         #    (600, 0.5),
         #    (300, 0.6),
         #    (100, 0.8),
         #    (0, 1.0)
         #]
# TO
#
#BATCH_THRESHOLDS: List[Tuple[int, BatchConfig]] = [
#    (3000, BatchConfig(2048, 0.25)),
#    (1500, BatchConfig(1024, 0.2)),
#    (1000, BatchConfig(512, 0.175)),
#    (600, BatchConfig(256, 0.15)),
#    (400, BatchConfig(128, 0.125)),
#    (200, BatchConfig(64, 0.10)),
#    (90, BatchConfig(32, 0.07)),
#    (25, BatchConfig(16, 0.05)),
#    (5, BatchConfig(8, 0.025)),
#    (0, BatchConfig(2, 0.015))
#]
# batch 3000 with 20 mins duration from 2026-12-04 17:18:00 to 2026-12-04 17:38:00

# batch 2000 with 20 mins duration from 2026-12-07 14:08:00 to 2026-12-07 14:28:00
# batch 2500 with 20 mins duration from 2026-12-07 14:34:00 to 2026-12-07 14:54:00

# The initial 5 mins the system was struggling with the bursty load, massive queue depth and long processing latency.
# But they both recovered after 5 mins so I wonder if it is related to the autoscaling setup. By comparing the
# k8s and system dashboards, the autoscaling was triggered during the initial 5 mins. I wonder if no scaling would the
# system perform better ?

# update autoscaling triggers for risk summary queues.
# batch 2500 with 20 mins duration from 2026-12-07 15:01:00 to 2026-12-07 15:21:00

# batch 1000 with 20 mins duration from 2026-12-07 16:15:00 to 2026-12-07 16:35:00
# batch 500 with 20 mins duration from 2026-12-07 17:00:00 to 2026-12-07 17:20:00
# batch 250 with 20 mins duration from 2026-12-08 08:45:00 to 2026-12-08 09:05:00
# batch 200 with 20 mins duration from 2026-12-08 09:13:00 to 2026-12-08 09:23:00
# batch 200 with 20 mins duration from 2026-12-08 09:50:00 to 2026-12-08 10:10:00 (Laptop low batter (~ 5%) might affect the performance)
# batch 250 with 20 mins duration from 2026-12-08 10:55:00 to 2026-12-08 11:15:00

## update the batch config, only allow up to batch size 64, control the feed flow into inference clients.
# batch 250 with 20 mins duration from 2026-12-08 12:05:00 to 2026-12-08 12:25:00

# update the  "--max-num-active-seqs", from "256" to "512",
# batch 250 with 20 mins duration from 2026-12-08 12:41:00 to 2026-12-08 13:01:00

# batch 1000 with 20 mins duration from 2026-12-08 13:25:00 to 2026-12-08 13:55:00

#" increase   ""--max-num-batched-tokens"", from 2048 to ""4096"",
# "--max-num-active-seqs", "512",
# batch 250 with 20 mins duration from 2026-12-08 14:50:00 to 2026-12-08 15:10:00

# "--max-num-batched-tokens", "4096"",
# "--max-num-active-seqs", "256",
# batch 250 with 20 mins duration from 2026-12-08 16:03:00 to 2026-12-08 16:23:00

# "--max-num-batched-tokens", "2048"",
# "--max-num-active-seqs", "256",
# batch 250 with 20 mins duration from 2026-12-08 16:50:00 to 2026-12-08 17:10:00

# "--max-num-batched-tokens", "2048"",
# "--max-num-active-seqs", "128",
# batch 250 with 20 mins duration from 2026-12-08 17:47:00 to 2026-12-08 18:07:00

# "--max-num-batched-tokens", "4096"",
# "--max-num-active-seqs", "128",
# batch 250 with 20 mins duration from 2026-12-09 08:43:00 to 2026-12-09 09:03:00
# batch 250 with 20 mins duration from 2026-12-09 11:45:00 to 2026-12-09 12:05:00
# performance improved and meet SLOs, suspect the iteration token was the bottleneck as the
# Max P99 iteration token is 2719 (which is much higher than the previous max batch
# token budget 2048).

# "--max-num-batched-tokens", "4096"",
# "--max_num_active_seqs", "128",
# increase batch size from 250 to 300
# batch 300 with 20 mins duration from 2026-12-09 13:52:00 to 2026-12-09 14:12:00
# Worse Performance => Max Job processing P95, VIP 22.3s, Free 14.3s

# "--max-num-batched-tokens", "4096"",
# "--max_num_active_seqs", "64",
# batch 250 with 20 mins duration from 2026-12-09 15:49:00 to 2026-12-09 15:09:00
# worse performance

# "--max-num-batched-tokens", "4096"",
# "--max_num_active_seqs", "128",
# batch 250 with 20 mins duration from 2026-12-10 08:31:00 to 2026-12-10 08:51:00 (vip job processing P95 did not meet its SLO)
# VIP job processing P95 exceeds SLO targets, 13.6s
# batch 250 with 20 mins duration from 2026-12-10 09:40:00 to 2026-12-10 10:00:00
# batch 250 with 20 mins duration from 2026-12-10 11:40:00 to 2026-12-10 12:00:00 (vip job processing P95 did not meet its SLO)
# batch 250 with 20 mins duration from 2026-12-10 12:10:00 to 2026-12-10 12:30:00 (vip job processing P95 did not meet its SLO)

# update RATIO_THRESHOLDS from (200, 0.6) to (200, 0.5),
# batch 250 with 20 mins duration from 2026-12-10 13:48:00 to 2026-12-10 14:08:00 ( VIP job processing P95 worsen)

# max-num-active-seqs 128
# max-num-batched-tokens, 6144
# batch 250 with 20 mins duration from 2026-12-10 14:12:00 to 2026-12-10 14:32:00 (worse)



# "--max-num-batched-tokens", "4096"",
# "--max_num_active_seqs", "128",
# batch 250 with 20 mins duration from 2026-12-10 14:50:00 to 2026-12-10 15:10:00 (worse)

# adaptive batch cap at 50
# "--max-num-batched-tokens", "4096"",
# "--max_num_active_seqs", "128",
# batch 250 with 20 mins duration from 2026-12-10 15:00:00 to 2026-12-10 15:20:00 (worse)
# FREE job processing P95 rising to 26.5s

# "--max-num-batched-tokens", "4096"",
# "--max_num_active_seqs", "128",
# batch 250 with 20 mins duration from 2026-12-10 15:34:00 to 2026-12-10 15:54:00
# batch 250 with 20 mins duration from 2026-12-10 16:03:00 to 2026-12-10 16:23:00


# update the autoscale triggers, suspect the queue wait P95 takes up the most of time for the job processing latency P95
# use more workers to execute queued jobs.
# batch 250 with 20 mins duration from 2026-12-10 16:39:00 to 2026-12-10 16:59:00
#⭐️| Tier | Target | New result | Headroom |
   #|---|---:|---:|---:|
   #| VIP | <10 s | **7.35 s ✅** | 2.65 s |
   #| FREE | <15 s | **9.48 s ✅** | 5.52 s |

# increase batch size from 250 to 300 with the same setup as above
# To see if the system can still meet its SLO with increased workload.
# batch 300 with 20 mins duration from 2026-12-10 17:51:00 to 2026-12-10 18:11:00

# batch 300 with 20 mins duration from 2026-12-10 18:16:00 to 2026-12-10 18:36:00
# batch 300 with 20 mins duration from 2026-12-10 18:36:00 to 2026-12-10 18:56:00






BATCH_SIZE=${BATCH_SIZE:-250}
URL=${URL:-http://localhost:80/risk_summary/async}
DURATION=1200
PAUSE_SECONDS=2
END_TIME=$((SECONDS + DURATION))

echo "Running burst load test for $DURATION seconds against $URL"
echo "Launching up to $BATCH_SIZE requests per wave with a ${PAUSE_SECONDS}s pause."

while (( SECONDS < END_TIME )); do
  echo "--> Launching a wave..."
  CREATED_AT=$(python3 -c 'import time; print(time.time())')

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