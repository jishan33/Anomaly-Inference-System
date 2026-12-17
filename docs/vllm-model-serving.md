
## Overview

The platform extends its asynchronous inference pipeline with GPU-backed text generation using vLLM. The risk-summary feature generates a short explanation from the facts supplied in a transaction request.

FastAPI handles submission and result retrieval. Redis holds queued jobs and completed results. Workers manage tier-specific queue processing, adaptive batching and inference orchestration, while vLLM loads the language model and executes generation on the GPU.

This separation allows worker capacity and model-serving configuration to be adjusted independently. Both layers still share an end-to-end latency budget: faster GPU execution alone cannot compensate for excessive time in the application queue.

The generated text is an explanation of supplied facts. It is not a validated risk score or a comprehensive assessment of customer behaviour.

---
## Actual Deployment

The experiment uses a hybrid deployment: application components run in the local Kubernetes environment, while the vLLM server runs separately on RunPod.


| Component | Deployment | Responsibility |
|---|---|---|
| FastAPI | Local Kubernetes | Accept requests, select a tier, check admission and expose result retrieval |
| Redis | Local Kubernetes | Hold tier queues, job results and dead-letter records |
| VIP and shared/FREE workers | Local Kubernetes | Consume the corresponding queues, form batches and call vLLM |
| vLLM | RunPod, one NVIDIA RTX A5000 | Load the language model and execute GPU inference |
| Prometheus and Grafana | Local environment | Collect and display application, serving and infrastructure metrics |


The GPU server is not deployed into the local Kubernetes cluster. A Kubernetes GPU deployment belongs in the separate proposed-design document.

The risk-summary path calls vLLM directly; Triton remains the serving layer for the anomaly-detection models. Triton registry aliases, canary routing and shadow validation should not be assumed to apply to the vLLM extension.


---

## Request Flow 

---

### Request Admission, Batch Processing, and Request Retrieval

The diagram shows logical application interactions. It omits ingress and provider proxy hops; confirm those hops before using it as a network deployment diagram. Redis queues and result storage are grouped into one participant because they belong to the same Redis service.

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant A as API
    participant R as Redis
    participant W as Tier worker
    participant V as vLLM on RunPod

    C->>A: Submit risk-summary request
    A->>A: Select tier and corresponding queue
    A->>R: Read selected tier queue depth
    R-->>A: Return queue depth

    alt Selected tier queue is full
        A->>A: Raise queue-full exception
        A-->>C: Reject request through exception handler
        Note over C,R: Load shedding — no job created or enqueued
    else Selected tier queue has capacity
        A->>A: Create job with ID, tier and timestamp
        A->>R: Enqueue job
        R-->>A: Confirm enqueue
        A-->>C: Return job ID

        Note over R,W: VIP and FREE use their corresponding queues and workers

        W->>R: Read tier queue depth
        R-->>W: Return queue depth
        W->>W: Select batch size and collection timeout
        W->>R: Collect jobs up to batch size or timeout
        R-->>W: Return collected jobs
        W->>W: Check job validity and expiry

        Note over W,V: Successful processing path shown below
        W->>W: Build prompts from supplied facts
        W->>V: Submit inference batch
        Note over V: Continuous batching schedules model execution
        V-->>W: Return generated summaries
        W->>R: Store results by job ID
        R-->>W: Confirm storage

        C->>A: Retrieve result using job ID
        A->>R: Read stored result
        R-->>A: Return result
        A-->>C: Return summary
    end
```

Result retrieval is illustrated after completion. Submission returns a job ID; it does not wait for model generation. Pending-result responses and client polling behaviour depend on the result endpoint implementation.

---
## Worker Failure Handling

```mermaid
sequenceDiagram
    autonumber
    participant R as Redis
    participant W as Tier worker
    participant V as vLLM on RunPod

    Note over R,W: Worker has collected jobs for a batch

    loop Each collected job
        W->>W: Check job age against job TTL
        alt Job expired
            W->>R: Write job to DLQ with expiry reason
        else Job is valid
            W->>W: Include job in inference batch
        end
    end

    opt Batch contains valid jobs
        W->>V: Submit inference batch

        alt Inference succeeds
            V-->>W: Return summaries
            W->>R: Store results by job ID
        else Inference fails or client times out
            Note over W: Client observes an error or timeout

            loop Each affected job
                W->>W: Evaluate retry eligibility
                alt Retry allowed
                    W->>W: Increment retry count
                    W->>R: Requeue into corresponding tier queue
                else Retry not allowed
                    W->>R: Write job to DLQ with failure reason
                end
            end
        end
    end
```

A job-age check before inference does not automatically cancel generation already in progress. A client timeout also does not, by itself, prove that server-side generation has stopped.

---
## Model and Serving Configuration

The configuration below combines the supplied launch arguments, startup log, NVIDIA-SMI output and worker request body. The startup log confirms the pinned model and tokenizer revisions and successful application startup.
Model and Runtime

| Setting                             | Recorded value |
|-------------------------------------|---|
| Model                               | `Qwen/Qwen2.5-1.5B-Instruct` |
| Served model name                   | `request-explainer` |
| GPU                                 | One NVIDIA RTX A5000 |
| Model dtype                         | `bfloat16` |
| Maximum model length                | 2,048 tokens, covering prompt and generated output |
| Tensor / pipeline parallel size     | 1 / 1 |
| vLLM engine version                 | `0.35.0` |
| NVIDIA-SMI version                  | `595.91.07` |
| NVIDIA driver version               | `595.91.07` |
| CUDA version reported by NVIDIA-SMI | `13.2` |
| PyTorch CUDA build version          | `13.2` |
| Model revision                      | `989aa7980e4cf806f80c7fef2b1adb7bc71aa306` |
| Tokenizer revision                  | `989aa7980e4cf806f80c7fef2b1adb7bc71aa306` |
| Prefix caching                      | Enabled in the supplied startup log |
| Chunked prefill                     | Enabled in the supplied startup log |
| MFU metrics                         | Enabled through `--enable-mfu-metrics` |

The model and tokenizer both load from the same pinned Hugging Face repository commit. The served model name, request-explainer, is the API-facing name and is separate from that revision.

### Generation Request
Each transaction becomes a separate conversation containing a shared system instruction and the transaction facts. The worker submits these conversations together through the batch endpoint.

The prompt instructs the model to explain the supplied risk assessment, acknowledge missing supporting evidence and avoid unsupported conclusions.
```python
conversations = [
    [
        {
            "role": "system",
            "content": (
                "Summarize the transaction's risk assessment using only the supplied facts. "
                "Explain the assigned risk label using the destination risk score and any "
                "risk signals provided. If no supporting signals are provided, say so. "
                "Do not infer missing facts or treat the risk label as proof of a scam."
            ),
        },
        {
            "role": "user",
            "content": request.model_dump_json(),
        },
    ]
    for request in requests
]

body = {
    "model": "request-explainer",
    "messages": conversations,
    "max_tokens": 300,
    "temperature": 0,
    "stream": False,
}

```
| Parameter | Value | Purpose |
|---|---|---|
| `model` | `request-explainer` | Selects the served model |
| `messages` | `conversations` | Supplies one conversation per transaction |
| `max_tokens` | `300` | Limits generated output to 300 tokens per completion |
| `temperature` | `0` | Uses greedy decoding |
| `stream` | `False` | Returns completed responses without streaming token chunks |

The 300-token output limit is separate from the 2,048-token total context limit. Reserving the full output allowance leaves up to 1,748 prompt tokens, including chat-template and special tokens.

| Parameter | Model-provided default | Worker request |
|---|---|---|
| `temperature` | `0.7` | Explicitly overridden to `0` |
| `top_p` | `0.8` | Omitted |
| `top_k` | `20` | Omitted |
| `repetition_penalty` | `1.1` | Omitted; inherited from the model configuration |

The explicit temperature=0 selects greedy decoding rather than random top-p sampling. The model's top_p=0.8 is therefore a configured sampling default, not evidence that this request randomly samples from that probability mass. See the vLLM sampling parameters.

Stop conditions and n are not explicitly set in the supplied request body; record their effective server/model defaults in the reproducible operations configuration.

---

## Scheduler Settings

The supplied launch configuration specifies:

| Setting | Configured value | Meaning |
|---|---|---|
| `max_num_seqs` | `256` | Maximum sequences processed in an iteration; also sizes model-runner capacity |
| `max_num_active_seqs` | `128` | Limits requests admitted into the scheduler's running set |
| `max_num_batched_tokens` | `4096` | Token-processing budget per iteration across scheduled sequences |

The active-request cap of 128 is within the runner capacity of 256. These limits are separate from Redis tier queue limits and worker batch sizes.

The 4,096-token iteration budget applies across scheduled sequences. The 2,048-token model length applies to each request's prompt and generated output, so the two settings do not conflict. See the vLLM engine arguments.

---

## Worker Integration

Workers perform the application-specific orchestration:
- Collect jobs from the appropriate tier queue using the adaptive batching policy.
- Check job eligibility, including expiry, before inference.
- Construct prompts using the supplied request facts.
- Submit generation requests and associate returned summaries with their original jobs.
- Store completed results in Redis for retrieval by job ID.
- Apply failure handling and emit application metrics.
  The extension uses vLLM's chat-completion batch endpoint, /v1/chat/completions/batch. This is an online batching extension, distinct from an offline file-based batch-processing workflow. Confirm the exact endpoint and response-to-job mapping against the current client implementation. See the vLLM serving API documentation.

The prompt asks the model to explain the request using only supplied facts. This constrains the intended task but does not guarantee factual correctness. Missing customer history must remain unknown rather than being inferred as if it were available.

--- 
## Batching and Scheduling

The pipeline contains two separate batching layers.

| Layer | Unit of work | Decision |
|---|---|---|
| Worker adaptive batching | Application jobs | How many jobs to collect and how long to wait, based on queue depth |
| vLLM continuous batching | Sequences and tokens | Which work to execute during each model iteration, subject to scheduler and memory constraints |

--- 

### Worker Adaptive Batching

The worker chooses a target batch size and collection timeout from the queue-depth policy. Larger batches can amortise request overhead, but can also increase collection time, inference turnaround and the amount of work affected by a failed batch call.

The complete threshold table belongs beside the worker configuration. Confirm the final VIP and FREE policies independently; experimental batch caps changed during tuning. A load-generator batch size is a third quantity: it describes submitted load, not necessarily the batch sent by a worker.


### vLLM Continuous Batching
vLLM schedules work across active requests as generation progresses. A submitted worker batch does not imply that all its sequences execute together in a single GPU iteration or finish simultaneously.

With chunked prefill enabled, prompt processing can be split across iterations and scheduled alongside decoding. The token budget influences how much work is scheduled per iteration. Tuning it changes the balance between prompt processing, ongoing generation and latency; a larger budget does not guarantee better end-to-end performance. See vLLM optimisation and tuning.

Both tiers share the GPU serving endpoint. Separate Redis queues and worker pools provide application-level separation, but this draft does not claim dedicated GPU capacity or VIP-aware scheduling inside vLLM.

---

## Serving Trade-offs

| Benefit | Trade-off |
|---|---|
| GPU inference is separated from queue processing | Remote calls introduce network latency and another failure boundary |
| Worker replicas can scale independently | More workers can increase pressure on the same GPU endpoint |
| Tier queues support separate admission and worker policies | Shared GPU execution can still couple the tiers' latency |
| Adaptive and continuous batching expose different tuning controls | Improvements must be validated across the entire job path |
| One model on one GPU keeps the experiment focused | The experiment does not demonstrate GPU failover or multi-GPU scaling |

## Related Documentation

| Document | Scope |
|---|---|
| `vllm-experiment-results.md` | Quality evaluation, workload definitions, benchmark evidence, optimisation findings, limitations, duration and actual costs |
| `vllm-operations.md` | Reproducible setup, startup, health checks, monitoring, troubleshooting and shutdown |
| `vllm-kubernetes-design.md` | Proposed GPU deployment; explicitly not deployed |

The existing vLLM load-testing findings are the source for the tuning discussion. Detailed results remain there until the experiment document is prepared.

---