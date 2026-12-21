# vLLM Operations

Scope and Deployment Status
This runbook covers the documented hybrid experiment: FastAPI, Redis and tier workers in local Kubernetes, with vLLM on one RunPod NVIDIA RTX A5000. It is based on the supplied configuration and experiment evidence.

The GPU server is not deployed in Kubernetes. See [serving architecture](vllm-model-serving.md) and [experiment results](vllm-experiment-results.md).


## Baseline Configuration & Reproducibility

### 1.Model & Inference Configuration

| Parameter                         | Configuration Value                                 |
|-----------------------------------|-----------------------------------------------------|
| Model                             | `Qwen/Qwen2.5-1.5B-Instruct`                        |
| API model name                    | `request-explainer`                                 |
| Model and tokenizer revision      | `989aa7980e4cf806f80c7fef2b1adb7bc71aa306`          |
| Precision / parallelism           | BF16; tensor and pipeline parallel size 1           |
| Context length                    | 2,048 tokens, including generated output            |
| Runner / active sequence limits   | 256 / 128                                           |
| Iteration token budget            | 4,096                                               |
| Worker adaptive batch cap         | 64 jobs                                             |
| Generation                        | `max_tokens=300`, `temperature=0`, `stream=false`   |
| GPU price reported for experiment | US$0.27/hour                                        |
| Driver                            | 595.91.07                                           |
| PyTorch CUDA build version        | 13.2, from the supplied `torch.version.cuda` output |
| Runtime records                   | 0.35.0                                              |
| Container image                   | image: `vllm/vllm-openai@sha256:626d4b152473e627bf5e90e91e4e37a654e9e3701c27926e89acec55a6cc3c56`  |


### 2. Infrastructure & Operational Configuration

| Component | configuration Details |
|---|---|
| Kubernetes resources | Namespaces: `default`, `keda`, `kube-system`. Worker deployments: `shared-worker`, `vip-worker`. |
| vLLM connection | `VLLM_URL` and `VLLM_API_KEY`, supplied through the worker’s Kubernetes Secret. |
| Admission | Queues: `risk_summary_free_jobs`, `risk_summary_vip_jobs`. Limits: `FREE_QUEUE_MAX_LOAD=3000`, `VIP_QUEUE_MAX_LOAD=3000`. |
| Worker batching | `app/inference/configs/batch_config.py`; maximum adaptive batch size: **64 jobs**. |
| Failure handling | HTTP timeout, retry limit/backoff and risk-summary job TTL. Configuration: `app/inference/configs/queue_config.py`. |
| Result storage | Result retention: **24 hours**. |
| Autoscaling | `k8s/vip-worker-autoscaling.yaml` and `k8s/shared-worker-autoscaling.yaml`. |

## Private Configuration and Secrets

Keep deployment-specific values in dedicated private secret files, separate from committed application manifests. Use the following separation; Secret object names and paths should match the repository's existing conventions.

| Private configuration | How it is consumed |
|---|---|
| `VLLM_URL` and `VLLM_API_KEY` in a dedicated Secret manifest | Inject into worker containers using `secretKeyRef` or `envFrom` |
| `vllm-server-metric-targets.yaml` in its own metrics-target Secret | Mount as a file for Prometheus file-based service discovery of the vLLM HTTP endpoint |
| `vllm-gpu-metric-targets.yaml` in its own metrics-target Secret | Mount as a file for Prometheus file-based service discovery of the GPU exporter endpoint |

Files containing actual secret values are excluded from Git using .gitignore. The target filenames above refer to data files stored inside Kubernetes Secrets. Keep their format consistent with the existing Prometheus configuration.

After creating or replacing a RunPod Pod:
1. Update VLLM_URL and both metrics-target files with the new endpoint details. The vLLM server uses container port 8000, and the GPU exporter uses 9835.
2. Use the target address format, scheme and metrics path expected by each Prometheus scrape configuration.
3. Apply the updated Secrets in the namespaces where the workers and Prometheus run.
4. Restart workers to load the updated environment variables.
5. Confirm that Prometheus can read the mounted target files and that both scrape targets are healthy.
   Keep scrape credentials in Prometheus’s authentication configuration. Ensure VLLM_API_KEY matches the key configured on the vLLM server.


## Startup

1. Select a RunPod GPU with the same specification as the experiment: one NVIDIA RTX A5000. Record the offered CPU/RAM and storage as well, because matching the GPU alone does not reproduce the entire environment.
2. Configure the recorded container image and startup command using the serving arguments below. If the template already supplies the vLLM entrypoint, provide only its expected arguments.
3. Configure HTTP exposure for the vLLM service on container port 8000 and the GPU metrics exporter on 9835.
4. For this development experiment, add the RunPod environment variable VLLM_SERVER_DEV_MODE=1. Configure the server API key through private environment settings to match the worker's key.
5. Attach the persistent volume containing the model cache and exporter script. Ensure the script exists at /workspace/metrics/nvml_exporter.py inside the container; attaching an empty volume does not create the script. Preserve its dependencies in the image or a recorded dependency file.
6. Start the Pod, record its ID and UTC start time, and run the environment checks below. Wait for model loading and compilation to finish. Do not start a second vLLM process if the launcher has already started it.
7. Once vLLM is ready, start the exporter in the background and verify port 9835 using the commands below. The exporter must listen on an interface reachable by the provider proxy, not only loopback, for remote scraping.
8. Update VLLM_URL, VLLM_API_KEY and the two private metrics-target files as needed. Verify server health and model identity locally, connectivity from a worker Pod, and both Prometheus scrape targets.
9. Start or resume application workers and submission traffic. Submit one risk-summary job through FastAPI and retrieve its result before running load tests.

VLLM_SERVER_DEV_MODE=1 enables development endpoints; it is not required for ordinary inference or /metrics. Keep these endpoints restricted to the experiment operator. Do not assume the inference API key protects administrative routes or the separate GPU exporter. Disable development mode for general/production traffic. See vLLM development mode.



## Environment Checks

```bash
nvidia-smi
python3 -c 'import vllm, torch; print("vLLM:", vllm.__version__); print("PyTorch:", torch.__version__); print("PyTorch CUDA build:", torch.version.cuda); print("CUDA available:", torch.cuda.is_available())'
```

Run these in the serving container, not the laptop's Python environment. Save the output with the run record.


## Serving Arguments 

The following command is configured as the RunPod container startup command. It starts the vLLM server automatically when the container launches. No separate manual server launch is required.

```bash
{
  "cmd": [
    "--model", "Qwen/Qwen2.5-1.5B-Instruct",
    "--served-model-name", "request-explainer",
    "--host", "0.0.0.0",
    "--port", "8000",
    "--max-model-len", "2048",
    "--max-num-seqs", "256",
    "--max-num-active-seqs", "128",
    "--max-num-batched-tokens", "4096",
    "--enable-mfu-metrics",
    "--revision", "989aa7980e4cf806f80c7fef2b1adb7bc71aa306",
    "--tokenizer-revision",  "989aa7980e4cf806f80c7fef2b1adb7bc71aa306"
  ]
}
```

Check the installed runtime's --help if an argument is rejected. Restore the tested image rather than silently deleting tuning arguments. Confirm prefix caching and chunked prefill in startup logs, and retain effective generation defaults alongside explicit request parameters.


## Health and Smoke Test
Inside the GPU container:

```bash
curl --fail --show-error --max-time 10 http://127.0.0.1:8000/health
curl --fail --show-error --max-time 10 http://127.0.0.1:8000/v1/models
curl --fail --show-error --max-time 10 http://127.0.0.1:8000/metrics
```

Verify that /v1/models advertises request-explainer. A successful health response does not verify the application batch path. Run a synthetic job through the actual worker client using /v1/chat/completions/batch, then verify the stored result and its job ID. Use the project's request fixture rather than inventing a transaction schema. Check that a multi-job batch maps each returned summary to the correct job.

From the worker environment, use its configured endpoint and authentication. Do not expose unauthenticated inference, metrics or administrative routes publicly. Do not paste credentials into run records.


## Start the GPU Metrics Exporter

Run these commands inside the RunPod GPU container. The exporter script is stored on the persistent volume at /workspace/metrics/nvml_exporter.py. Check that an exporter is not already listening on port 9835 before starting another instance.

Use nohup to keep the exporter running after disconnecting SSH or closing the terminal:

```bash
nohup python3 /workspace/metrics/nvml_exporter.py \
  > /workspace/metrics/nvml_exporter.log 2>&1 < /dev/null &
echo $! > /workspace/metrics/nvml_exporter.pid
```

Verify that it is listening and returning metrics:

```bash
ss -ltnp | grep ':9835'
curl -s http://127.0.0.1:9835/metrics | head
```

If the endpoint does not respond, inspect /workspace/metrics/nvml_exporter.log. Confirm the corresponding Prometheus scrape target is healthy as well; a local response alone does not establish remote scraping.

nohup does not restart the exporter after a crash or Pod restart. Rerun the startup commands after restarting the Pod, or configure a process supervisor. The script persists on the volume, but the running process does not. The > redirection overwrites the previous log on each launch; archive it first if needed.


## Monitoring During a Run
This is the checklist of dashboards and signals to watch while a load test is running. It helps detect overload, locate the bottleneck and confirm that monitoring is collecting evidence. The resulting measurements and comparisons belong in [the experiment results](vllm-experiment-results.md); this section explains what the operator should watch.

| Layer | Signals | Operational question |
|---|---|---|
| Admission | Submissions, acknowledgements, rejection counts by tier | Is the offered load being accepted? |
| Application queue | Depth, queue-wait latency, oldest job age where available | Is backlog accumulating toward expiry? |
| Worker | Actual batch sizes, replicas, processing latency, client errors | Can workers feed and drain the serving layer? |
| vLLM | Running/waiting requests, TTFT, ITL, TPOT, decode latency, preemptions, KV-cache usage | Is serving becoming the bottleneck? |
| GPU | Utilisation, memory usage, device errors | Is the device healthy and capacity sufficient? |
| Completion | Job latency, results retrieved, retries, expiry and DLQ counts | Are accepted jobs completing usefully? |
| Monitoring | Scrape health and missing samples | Is the evidence complete? |

High GPU memory usage alone is not proof of memory pressure: allocated cache memory and active KV-cache usage are different measurements. Investigate allocation failures, preemptions and latency together.

The job-latency query is:

```promql
histogram_quantile(
  0.95,
  sum by (le, queue_name) (
    rate(job_processing_latency_seconds_bucket[5m])
  )
)
```
Record the maximum observed value during the run: VIP must remain at or below 10 seconds, FREE at or below 15 seconds for the test's latency criterion. Preserve the time range, query step and histogram buckets. Record warm-up separately and do not silently remove startup breaches. Missing scrape data is not a zero-error observation.



## Troubleshooting Runbook

| Symptom | Check first | Action | Recovery verification |
|---|---|---|---|
| Startup fails | First error in startup logs; image/version; supported flags; `nvidia-smi`; available disk; cache permissions; model download/revision | Correct the specific failure; restore tested image/configuration. Allow measured model-load/compile time. Avoid repeated blind restarts. | Health, model identity and full application smoke test pass |
| GPU memory pressure / CUDA OOM | Concurrent GPU processes; context and output lengths; active requests; startup versus runtime OOM; preemptions | Pause load. Remove unintended competing workloads. Restore tested limits. If needed, reduce concurrency/token budget and remeasure; distinguish model-allocation failures from cache pressure. | No new OOM/preemption growth; successful smoke test and stable latency under controlled load |
| Redis queues grow | Per-tier arrivals versus completions; worker replicas and errors; actual batch sizes; vLLM waiting requests | If vLLM has headroom, restore worker capacity and inspect autoscaler triggers. If vLLM is also backed up, reduce offered load and retain tier admission limits. Keep worker batch cap at 64. | Backlog and oldest-job age fall; completion rate recovers; tier latency passes |
| Requests time out | Worker HTTP timeout; proxy/network errors; serving health; queue and generation duration; retries | Check endpoint reachability from the worker. Reduce overload. Align timeout and retry budget with the job deadline; do not merely extend all timeouts. | Batch call and result retrieval succeed; retries, client errors and DLQ counts stop increasing |


A timeout does not prove generation stopped on the server. Inspect job/result state before replaying work. Avoid bulk DLQ replay until the fault is fixed and duplicate-processing behaviour is understood. Keep original job IDs, failure reasons and timestamps as evidence.

For local Kubernetes diagnostics, substitute the actual namespace and deployment names:

```bash
kubectl -n <namespace> get pods
kubectl -n <namespace> get hpa
kubectl -n <namespace> describe pod <worker-pod>
kubectl -n <namespace> logs deployment/<worker-deployment> --since=10m
```


## Controlled Shutdown and Cost Check

1. Stop the load generator and stop new submissions. Keep workers and vLLM available while draining accepted work.
2. Verify both tier queues and in-flight work have drained, and that completed results are stored. Queue depth zero alone does not prove completion. Account explicitly for expired or failed jobs.
3. Save benchmark exports, runtime logs, configuration, run times and required result/DLQ evidence outside ephemeral storage.
4. Stop workers after draining; account for autoscalers that could restore replicas. Stop the serving process gracefully through its launcher.
5. Stop or terminate the RunPod resource in the provider console. Stopping only the Python process does not release the rented GPU.
6. Verify resource state and billing in the console. Inspect retained Pod storage, network volumes and any other billable resources. Export needed data before deleting storage or terminating resources.
   
Stopping a RunPod Pod releases its GPU and can leave retained storage; restarting on that machine may find no GPU available. Storage retention and termination behaviour depend on the storage type. Check the provider's current Pod storage documentation before deleting resources.

👉 The GPU rate used for this experiment was US$0.27/hour. After load testing, manually stop the GPU Pod in the RunPod console to avoid continued GPU charges.


## Five-Minute Demonstration
Demonstrate the GPU-powered risk summary service running on an NVIDIA RTX A5000, using the vllm demo slides as a visual guide.

## Video Demonstration
- [View the demo video](https://www.youtube.com/watch?v=8limmO3j780)
- [View the demo slides](vllm-demo.pdf)

| Time | Demonstrate |
|---|---|
| 0:00–1:00 | Introduce the service, verify that it is live, and confirm that all Kubernetes Pods and the RunPod GPU Pod are running. |
| 1:00–2:25 | Submit a synthetic job and retrieve its generated summary from Redis through FastAPI using the job ID. |
| 2:25–4:00 | Show key metrics, including queue depth, TTFT, ITL, end-to-end latency, GPU utilisation and VRAM usage. |
| 4:00–4:20 | Show the request flow, result storage and result retrieval. |
| 4:20–5:50 | Show the scheduler comparison: maximum active sequences changed from 256 to 128 and the iteration token budget from 2,048 to 4,096. The slides report approximately 20 ms lower P95 TTFT and ITL, and 330 ms lower P95 decode latency. |
| 5:50–6:55 | Show the worker comparison: workers scale up and adaptive batches are capped at 64. The slides report P95 queue-wait reductions of 840 ms for VIP and 1.87 s for FREE. |

Use saved dashboards and the comparison slide to present the measured changes. Keep test conditions and detailed measurements in the [experiment results](vllm-experiment-results.md).
The demonstration uses synthetic traffic, and summaries are based only on supplied facts.


## References
1. [vLLM engine arguments](https://docs.vllm.ai/en/v0.35.0/configuration/engine_args/)
2. [vLLM production metrics](https://docs.vllm.ai/en/latest/usage/metrics/)
3. [RunPod: zero GPUs after restart](https://docs.runpod.io/pods/troubleshooting/zero-gpus)
