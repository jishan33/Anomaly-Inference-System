
# vLLM Experiment Results

## Summary
The risk-summary extension was tested to find an operating point that meets VIP and FREE latency targets and to identify which parts of the inference pipeline benefit from tuning.

At load-generator batch size 250, the baseline recorded maximum observed job-processing P95 values of 13.2 seconds for VIP and 14.3 seconds for FREE. VIP exceeded its 10-second target.

Reducing maximum active sequences from 256 to 128 and increasing the iteration token budget from 2,048 to 4,096 improved the observed vLLM serving metrics:

| Serving metric | Observed change |
|---|---|
| vLLM waiting requests | Dropped to zero |
| Time to first token (TTFT) P95 | Approximately 20 ms lower |
| Inter-token latency (ITL) | Approximately 20 ms lower initially and 5 ms lower later |
| Time per output token (TPOT) | Approximately 7 ms lower initially |
| Tokens per iteration P99 | 2,734 → 2,539 tokens |
| Tokens per iteration P95 | 250 → 126 tokens |
| Decode latency | 1.87 s → 1.54 s |

These observations describe serving behaviour during scheduler tuning; the initial and later latency reductions are separate observations, not additive improvements. The waiting-request count refers to vLLM's queue, not the application Redis queues.

The tuned scheduler configuration produced an initial passing job-latency result, but only 3 of 6 additional runs met both tier targets. The worker adaptive batch size was capped at 64 because experiments showed that latency and the number of vLLM waiting requests began spiking when worker batches exceeded 64 jobs. The final configuration combined this cap with the tuned scheduler settings and earlier autoscaling of VIP and shared workers from two to three replicas. It recorded 7.35 seconds for VIP and 9.48 seconds for FREE, followed by 5 of 5 additional passing validation tests.

During testing, zero failures and zero rejections were observed, with 100% job completion, submission and API success. These observations apply to the tested workload and period.

The main finding is that scheduler tuning and application queue processing must be evaluated together. Queue-wait measurements and improved results after worker scaling support insufficient worker concurrency as a contributing bottleneck.

---

## Service Objectives
| Objective | Target | Observed outcome |
|---|---|---|
| VIP job latency | At least 95% of accepted VIP jobs have a retrievable result within 10 seconds | Final recorded max P95: 7.35 s |
| FREE job latency | At least 95% of accepted FREE jobs have a retrievable result within 15 seconds | Final recorded max P95: 9.48 s |
| Completion reliability | Per tier, at least 99.9% of accepted jobs produce a valid, retrievable result before the documented deadline | Zero failures; 100% job completion success during testing |
| Submission availability | Per tier, at least 99.9% of valid submissions within supported traffic limits are enqueued and acknowledged | Zero rejections; 100% submission success during testing |

Latency pass/fail labels refer only to the latency targets. A run can complete every job successfully while missing a latency target.

Job-latency results report the maximum observed rolling five-minute job-processing P95 for each queue. A test passes the latency criterion when this value remains at or below 10 seconds for VIP and 15 seconds for FREE throughout the evaluated test period. This assesses the observed P95 values; individual jobs can exceed the target.

```promql
histogram_quantile(
  0.95,
  sum by (le, queue_name) (
    rate(job_processing_latency_seconds_bucket[5m])
  )
)
```

---

## Workload and Measurement Scope

| Item | Configuration or observation |
|---|---|
| Workload | Concurrent requests to the risk-summary extension |
| Initial test | Load-generator batch size 100 for 20 minutes |
| Highest passing baseline load tested | Batch size 200 |
| First baseline latency breach | Batch size 250; VIP exceeded 10 seconds |
| Tuning workload | Batch size 250 for Tests 0–7 |
| Initial workers | Two VIP and two shared workers |
| Final workers | VIP and shared workers scaled from two to three replicas |
| Higher-load validation | Batch size 300; three passing runs |

The deployment uses local application workers and a remote RunPod vLLM server with one NVIDIA RTX A5000 serving Qwen2.5-1.5B-Instruct. See [vLLM Model Serving](vllm-model-serving.md) for architecture and serving configuration.

The experiment distinguishes submission settings, worker batches and measured rates: 


| Quantity | Meaning |
|---|---|
| Load-generator batch size | The submission-load parameter used by the test script |
| Worker adaptive batch size | The number of application jobs collected for an inference call |
| vLLM batch API request rate | HTTP batch calls per second received by the serving endpoint |
| Queue ingress rate | Application jobs entering each tier queue per second |
| Queue processing rate | Application jobs recorded as processed per tier per second; retain the counter definition to identify its exact measurement boundary |

A batch API call can contain multiple conversations. Its request rate is therefore not a job-throughput measurement. The queue rates below measure application jobs and are labelled jobs/s to distinguish them from serving HTTP calls/s. They do not establish completed-result throughput unless the processing counter is recorded after successful result storage.

---

## Configuration Iterations

All tests below used load-generator batch size 250. Run IDs identify the corresponding experiment spreadsheet rows.

| Test | Run ID  | Max active sequences | Batched tokens | VIP / shared replicas | Worker batching change                              |
|---|---------|---:|---:|---|-----------------------------------------------------|
| 0 | RUN-041 | 256 | 2,048 | 2 / 2 | Baseline policy                                     |
| 1 | RUN-042 | 512 | 2,048 | 2 / 2 | Adaptive batch cap 128                              |
| 2 | RUN-043 | 512 | 4,096 | 2 / 2 | Adaptive batch cap 128                              |
| 3 | RUN-044 | 256 | 4,096 | 2 / 2 | Adaptive batch cap 128                              |
| 4 | RUN-047 | 128 | 4,096 | 2 / 2 | Adaptive batch cap 128                              |
| 5 | RUN-048 | 128 | 6,144 | 2 / 2 | Adaptive batch cap 128                              |
| 6 | RUN-049 | 128 | 4,096 | 2 / 2 | Adaptive batch cap 50                               |
| 7 | RUN-050 | 128 | 4,096 | 3 / 3 | Adaptive batch cap 64; autoscaling triggers updated |

---

## Benchmark Results

| Test | Run ID | vLLM batch API rate (req/s) | VIP max P95 | FREE max P95 | Latency result                                 |
|---|---|---:|---:|---:|------------------------------------------------|
| 0 | RUN-041 | 1.90 | 13.20 s | 14.30 s | Fail: VIP                                      |
| 1 | RUN-042 | 1.87 | 12.50 s | 14.40 s | Fail: VIP                                      |
| 2 | RUN-043 | 1.84 | 12.90 s | 14.10 s | Fail: VIP                                      |
| 3 | RUN-044 | 1.89 | 13.50 s | 14.30 s | Fail: VIP                                      |
| 4 | RUN-047 | 2.02 | 9.79 s | 13.30 s | Pass in this run; inconsistent repeats         |
| 5 | RUN-048 | 1.71 | 13.90 s | 14.40 s | Fail: VIP                                      |
| 6 | RUN-049 | 1.33 | 14.40 s | 26.50 s | Fail: both tiers                               |
| 7 | RUN-050 | 1.96 | 7.35 s | 9.48 s | Pass; five additional passing validation tests |

## Baseline-to-Final Improvement

| Tier | Test 0 | Test 7 | Reduction | Relative reduction | Final headroom |
|---|---:|---:|---:|---:|---:|
| VIP | 13.20 s | 7.35 s | 5.85 s | 44.3% | 2.65 s below the 10 s target |
| FREE | 14.30 s | 9.48 s | 4.82 s | 33.7% | 5.52 s below the 15 s target |

---

## Optimisation Findings
### Scheduler Tuning Alone Was Inconsistent

Increasing active sequences from 256 to 512 slightly improved VIP latency at the 2,048-token budget, but did not meet its target. Raising the budget to 4,096 with 512 active sequences still failed VIP.

With 128 active sequences and 4,096 batched tokens, Test 4 passed at VIP 9.79 s and FREE 13.30 s, leaving only 0.21 s of VIP headroom. Only half of six additional runs passed. Raising the token budget further to 6,144 worsened latency.

The configuration with the highest recorded batch API request rate, Test 4 at 2.02 req/s, was not the most consistent configuration for job latency.

### Queue Wait Motivated Earlier Worker Scaling

Maximum observed queue-wait P95 reached 7.27 s for VIP and 8.84 s for FREE during the bottleneck investigation. This motivated increasing worker concurrency before job latency exceeded its targets.

In Test 3, vLLM waiting requests dropped to zero while VIP job latency still failed. Serving-queue health alone therefore did not establish acceptable end-to-end performance.

Queue-wait and end-to-end percentiles indicate where to investigate; dividing or adding those percentiles does not establish an exact per-job latency breakdown.

### Autoscaling and Worker Batching Improved the Final Outcome

The final setup used 128 active sequences, 4,096 batched tokens and an adaptive worker batch cap of 64, together with these autoscaling thresholds:

| Worker group | Queue-depth trigger | Worker-processing P95 trigger |
|---|---:|------------------------------:|
| VIP | Greater than 50 |          Greater than 1.8 s   |
| Shared / FREE | Greater than 60 |            Greater than 2.0 s |

Both worker groups scaled from two to three replicas. The resulting latency improvement and passing repeats support the combined configuration. Because batching policy also changed between Tests 6 and 7, that comparison does not isolate worker replica count as the sole cause.

These thresholds are empirical choices for this workload, rather than universal failure boundaries. The exact autoscaler queries, polling and cooldown settings belong in deployment configuration.

---

## GPU Utilisation and VRAM Usage
Across the tests, GPU utilisation remained close to 100% and VRAM usage around 96% while load was running, including after latency improved. These are observations during active testing, not separately calculated whole-run averages.

| Signal | Interpretation |
|---|---|
| GPU utilisation near 100% | The GPU was executing kernels for nearly all of the sampled time. Sustained prefill and decode work can keep it busy even when scheduling changes improve request latency. |
| VRAM usage around 96% | Most device memory was occupied. Serving memory includes model weights, allocated KV-cache storage and runtime allocations such as workspaces and CUDA graph memory. |
| KV-cache usage around 35% at the initial latency breach | This measures use of the serving cache, rather than total device memory. It can be substantially lower than the VRAM-used percentage. |

Why these values stay high: GPU utilisation measures activity over time, not the percentage of peak FLOPS achieved or whether every compute unit is fully occupied. Shorter or better-scheduled iterations can improve latency while the GPU remains continuously active. See NVIDIA's utilisation definitions.

Likewise, memory allocated for a KV-cache pool can remain resident even when only part of that pool is in use by requests. This, together with model and runtime memory, explains how high VRAM usage can coexist with lower KV-cache usage. Exact allocation behaviour depends on the vLLM version and cache configuration; the observed 96% alone does not identify the memory breakdown or imply that gpu_memory_utilization was configured to 0.96. See vLLM memory configuration.

Here, VRAM usage means used device-memory bytes divided by total device-memory bytes, not NVML's separate memory read/write activity metric. Preserve the exporter query with the dashboard evidence.

At the initial latency breach, vLLM waiting requests and TTFT/ITL increased despite KV-cache usage remaining around 35%. High GPU activity and VRAM usage alone therefore did not establish cache exhaustion, a compute-bound bottleneck or an absolute capacity limit. The useful outcome was improved latency and queue behaviour at similarly high GPU activity; assess capacity using those signals alongside throughput, preemptions and allocation failures.

---

## GPU Cost
The experiment used one NVIDIA RTX A5000 on RunPod at 0.27 USD per hour. A 20-minute run costs approximately 0.09 USD in GPU compute.

Total compute cost depends on all billable time, including setup, warm-up, testing and idle periods. Storage charges are additional; total experiment duration and actual charges remain to be recorded.