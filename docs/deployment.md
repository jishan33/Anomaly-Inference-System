# Deployment

## Overview

The platform uses local Kubernetes for FastAPI, Redis, workers, Triton and monitoring, with vLLM deployed separately on a RunPod GPU Pod. Docker builds the application and Triton images, while Kubernetes manifests define the local workloads, configuration and autoscaling.

| Environment | Purpose |
|---|---|
| Local Kubernetes | Application deployment, tier workers, Triton, autoscaling and monitoring |
| RunPod | vLLM serving on one NVIDIA RTX A5000, with a GPU metrics exporter |

The vLLM experiment does not run entirely in Kubernetes. FastAPI, Redis and workers run locally, while workers call the remote RunPod vLLM endpoint. Triton serves the anomaly detection models inside Kubernetes.

See [architecture](01-architecture.md) for request and result flows, and [vLLM operations](vllm-operations.md) for GPU startup, configuration and troubleshooting.

## Deployment Locations

| Component | Location | Connection |
|---|---|---|
| FastAPI | Local Kubernetes | Exposed through the application's local ingress/service setup |
| Redis | Local Kubernetes | Internal Redis Service |
| VIP and shared workers | Local Kubernetes | Redis, Triton and the configured remote vLLM endpoint |
| Triton | Local Kubernetes | Internal ClusterIP Service |
| Prometheus and Grafana | Local Kubernetes | Application, serving and infrastructure metrics |
| kube-state-metrics | Local Kubernetes | Kubernetes resource-state metrics |
| vLLM | RunPod GPU Pod | Server listens on container port 8000 |
| GPU metrics exporter | RunPod GPU Pod | Exporter listens on container port 9835 |

RunPod's externally exposed addresses may differ from the container ports. Use the endpoints provided for the running Pod in the worker and Prometheus configuration.

## Prerequisites

Before applying the manifests:

- Enable the local Kubernetes cluster and select the intended `kubectl` context and namespace.
- Make application images available to that cluster. A Docker build alone does not guarantee image availability in every Kubernetes setup.
- Install KEDA before applying `ScaledObject` resources. Ensure the metrics APIs required by configured CPU-based autoscalers are available.
- Prepare the ConfigMaps and private Secrets referenced by the workloads.
- For vLLM, start and verify the RunPod GPU service using the operations guide.
- For Triton, prepare the model artifacts expected by the model repository and build the Triton image.

Commands below assume the repository root and the active namespace. Add `-n <namespace>` when targeting another namespace.

## Deployment Workflow

### 1. Prepare the Serving Path

**vLLM:** configure the RunPod GPU container with the documented model, image and startup command. The container launches vLLM automatically; do not start a second server manually. Wait for model loading and compilation, verify `/health` and `/v1/models`, and start the GPU metrics exporter as described in [vLLM operations](vllm-operations.md).

The experiment serves `Qwen/Qwen2.5-1.5B-Instruct` under the API name `request-explainer`. It uses a pretrained model; training is not a prerequisite for deploying this path.

**Triton:** prepare the anomaly detection artifacts in the model repository. Train or update models when needed, then package them into the serving image. See [Triton serving](triton-model-serving.md) and [model rollout](triton-model-rollout.md).

### 2. Build the Images

Build the application image:

```bash
docker build -t anomaly-inference-system:latest .
```

If deploying Triton, also build its image:

```bash
docker build -t triton:latest ./triton
```

For a cluster that cannot access local images, publish them to an accessible registry or load them using the cluster's supported workflow. Match manifest image references and pull policies to that workflow. Record the image version or digest used for benchmark runs.

### 3. Configure and Apply Kubernetes Resources

Manifests are maintained under `k8s/`. Apply required Secrets and ConfigMaps before starting their consuming workloads.

Apply the top-level manifests:

```bash
kubectl apply -f k8s/
```

This command does not recursively apply subdirectories. Apply any required nested manifest directories separately, following the repository layout.

### 4. Restart Workloads When Required

After changing configuration supplied as environment variables, restart the affected workloads so new Pods receive it:

```bash
kubectl rollout restart deployment shared-worker vip-worker anomaly-inference-system
```

Restart only the deployments affected by the change. A manifest change to a Deployment's Pod template already triggers a rollout; an additional manual restart is not required in that case.

Wait for application rollouts:

```bash
kubectl rollout status deployment/anomaly-inference-system
kubectl rollout status deployment/vip-worker
kubectl rollout status deployment/shared-worker
```

If Triton was deployed or updated, also check its rollout and model-loading logs.

### 5. Validate Before Load Testing

Verify health, connectivity, model identity, metrics and one complete job lifecycle using the checks below. Run load tests only after a submitted job produces a retrievable result.

## Configuration Management

| Configuration | Storage and scope                                                                         |
|---|-------------------------------------------------------------------------------------------|
| Queue limits, VIP/FREE processing ratio, worker batching and job TTL | Application configuration/ConfigMaps                                                      |
| Result retention | Application configuration; new completed results expire after 24 hours                    |
| Model aliases, versions, rollout mode and canary percentage | Kubernetes ConfigMap for the Triton anomaly-detection path                                |
| `VLLM_URL` and `VLLM_API_KEY` | Kubernetes Secrets                                                                        |
| vLLM server and GPU metrics targets | Kubernetes Secrets. Separate metrics-target Secrets mounted for Prometheus file discovery |
| vLLM model and scheduler arguments | RunPod container startup configuration                                                    |

Files containing actual secret values are excluded from Git using `.gitignore`.

Configuration can be changed without rebuilding application images when the relevant setting is externalised. Environment-variable changes require replacement Pods; mounted configuration reload behaviour depends on how the consuming process reads it.

After creating or replacing a RunPod Pod:

1. Update the worker endpoint and both metrics-target files with the new connection details.
2. Apply the updated Secrets in the consuming workloads' namespaces.
3. Restart workers that receive changed values through environment variables.
4. Verify worker connectivity and both Prometheus scrape targets.

The worker API key must match the server-side key. Detailed Secret names, mounted target paths and startup arguments belong in [vLLM operations](vllm-operations.md).

## Service Discovery

Kubernetes workloads use Services and cluster DNS for internal communication. For Services in the `default` namespace, examples include:

- `redis.default.svc.cluster.local`
- `triton.default.svc.cluster.local`
- `prometheus-service.default.svc.cluster.local`

Use the actual Service names and namespace from the manifests. Workers reach Triton through its internal Service and vLLM through the remote URL configured in `VLLM_URL`.

## Health Checks

FastAPI exposes `/livez` and `/readyz` for Kubernetes probes:

| Check | Effect |
|---|---|
| Liveness | Repeated failure causes Kubernetes to restart the affected container |
| Readiness | Failure marks the Pod unready and removes it from normal Service traffic |

The RunPod vLLM server is checked separately through `/health`. Verify `/v1/models` to confirm the expected served model. A healthy server alone does not verify worker authentication, batch processing or Redis result storage.

## Scaling Strategy
| Component | Scaling strategy |
|---|---|
| FastAPI | HPA based on CPU utilisation |
| VIP and shared workers | KEDA using queue depth, worker-processing latency and CPU utilisation |
| Triton | KEDA using Triton queue latency, request latency and CPU utilisation |
| RunPod vLLM | One GPU serving instance, managed separately; no automatic GPU scaling |

KEDA uses an HPA to scale its target workload. Avoid configuring a competing standalone HPA for the same target.

Worker scaling increases application processing concurrency; it does not add GPU capacity. More workers can drain Redis queues faster but may increase contention at the shared vLLM endpoint. See [experiment results](vllm-experiment-results.md).

## Deployment Validation

| Check | Expected observation |
|---|---|
| Kubernetes workloads | Required Pods are running and ready, without unexplained restart loops |
| FastAPI | Health endpoints pass and the API accepts a synthetic request |
| Redis | Workers can consume jobs and store results |
| vLLM, when enabled | Health passes, `request-explainer` is listed, and a worker inference call succeeds |
| Triton, when enabled | Expected models load and a prediction succeeds |
| Result retrieval | The submitted job's result is available through FastAPI by job ID |
| Prometheus | Required local and RunPod scrape targets are healthy |
| Grafana | Dashboards display current queue, worker, serving and GPU metrics |
| Autoscaling | Configured scaling resources report healthy status and respond during the test |

Useful Kubernetes checks:

```bash
kubectl get pods
kubectl get deployments
kubectl get hpa
kubectl get scaledobjects
kubectl logs deployment/shared-worker --since=10m
kubectl logs deployment/vip-worker --since=10m
```

Open the application documentation at `http://localhost/docs` when using the documented local ingress setup.

For monitoring, run each port-forward in a separate terminal:

```bash
kubectl port-forward svc/prometheus-service 9090:9090
```

```bash
kubectl port-forward svc/grafana-service 3000:3000
```

Prometheus is available at `http://localhost:9090`, and Grafana at `http://localhost:3000` while the corresponding port-forward is active.

## Shutdown

Stop new load, allow accepted jobs to finish and save the required experiment results. Stop the application workers as appropriate, accounting for autoscalers, then manually stop the RunPod GPU Pod and confirm its state in the console.

Stopping only the load generator or vLLM Python process does not stop rented GPU billing. The GPU rate used in the experiment was **US$0.27/hour**.

## Related Documentation

- [Architecture](architecture.md)
- [Observability](observability.md)
- [Triton serving](triton-model-serving.md)
- [Model rollout](triton-model-rollout.md)
- [vLLM model serving](vllm-model-serving.md)
- [vLLM operations](vllm-operations.md)
- [vLLM experiment results](vllm-experiment-results.md)
