import logging
import time

from app.api.models.transaction import Transaction
from app.inference.batch_helper import parse_raw_job, should_drop_job, record_queue_depth_metric, \
    _determine_workload_processor
from app.inference.configs.queue_config import OptionalRawJob, Tier, Queue
from app.inference.models.risk_summary_model import RiskSummaryResponse
from app.inference.models.prediction_model import PredictionResult
from app.inference.models.queue_job_model import QueueJob
from app.inference.queue_service import save_result, requeue_or_dlq_failed_batch
from app.shared.metrics import WORKER_PROCESSING_LATENCY, REDIS_OPERATION_FAILURES_TOTAL
from app.shared.metric_utils import record_batch_metrics, observe_queue_wait_time, \
    record_metric_safely
from app.shared.redis import redis_circuit_breaker, redis_client
from dataclasses import dataclass

logger = logging.getLogger(__name__)

@dataclass
class FetchBatchResult:
    batch: list[QueueJob]
    flush_reason: str = "unknown"


def _fetch_batch(queue_name: Queue,
                 max_batch_size: int,
                 max_wait_time: float,
                 poll_interval_seconds: float = 0.01,
                 ) -> FetchBatchResult:

    """
    Fetches a batch of jobs from Redis.

    Flush reasons:
    - max_batch_size: batch reached configured max size
    - max_wait_time: batch waited long enough and should be processed
    - queue_empty: queue had no jobs before any batch was formed
    - redis_unavailable: Redis read failed
    """
    batch: list[QueueJob] = []
    start_monotonic = time.monotonic()

    while len(batch) < max_batch_size:
        elapse = time.monotonic() - start_monotonic

        if batch and elapse >= max_wait_time:
            return FetchBatchResult(batch=batch, flush_reason="max_wait_time")

        try:
            raw_job: OptionalRawJob = redis_circuit_breaker.call(
                lambda: redis_client.lpop(queue_name),
                operation_name="redis_lpop",
            )
        except Exception as e:
            REDIS_OPERATION_FAILURES_TOTAL.labels(
                operation="redis_lpop",
                queue_name=queue_name
            ).inc()

            logger.warning("Redis unavailable during lpop: %s", e)
            return FetchBatchResult(batch=batch, flush_reason="redis_unavailable")

        if raw_job is None:
            if not batch:
                return FetchBatchResult(batch=batch, flush_reason="empty_queue")

            time.sleep(poll_interval_seconds)
            continue

        job = parse_raw_job(raw_job, queue_name)
        if job is None:
            continue

        if should_drop_job(job, raw_job, queue_name):
            continue

        batch.append(job)

    return FetchBatchResult(batch=batch, flush_reason="max_batch_size")


async def process_batch(
        queue_name: Queue,
        tier: Tier,
        max_batch_size: int,
        max_wait_time: float,
        worker_role: str,
) -> bool:
    start_processing = time.perf_counter()
    record_queue_depth_metric(queue_name, tier, worker_role)

    """
    Fetches, observes, executes, and stores results for one batch.

    Returns:
    - True if a batch was processed successfully
    - False if no work was processed or processing failed
    """
    fetch_result = _fetch_batch(queue_name=queue_name, max_batch_size=max_batch_size, max_wait_time=max_wait_time)

    batch: list[QueueJob] = fetch_result.batch
    if not batch:
        return False

    record_batch_metrics(
        batch=batch,
        tier=tier,
        worker_role=worker_role,
        queue_name = queue_name,
        flush_reason=fetch_result.flush_reason,
    )
    observe_queue_wait_time(
        batch=batch,
        tier=tier,
        worker_role=worker_role,
        queue_name=queue_name,
    )


    transactions_with_job_ids: list[tuple[Transaction, str]] = [(job.request, job.job_id) for job in batch]
    try:
        results: list[PredictionResult] | list[RiskSummaryResponse] = await _determine_workload_processor(queue_name, transactions_with_job_ids, tier)

    except Exception as e:
        num_jobs = len(batch)
        logger.warning("Batch inference failed for %s jobs: %s", num_jobs, e)

        requeue_or_dlq_failed_batch(
            batch=batch,
            queue_name=queue_name,
            reason="batch_inference_failed",
        )

        return False

    else:
        duration_seconds = time.perf_counter() - start_processing
        record_metric_safely(
            lambda: WORKER_PROCESSING_LATENCY.labels(
                worker_role=worker_role,
                tier=tier,
                queue_name=queue_name,
            ).observe(duration_seconds)
        )


    if len(results) != len(batch):
        logger.error(
            "Batch result count mismatch. jobs=%s results=%s",
            len(batch),
            len(results),
        )
        for job in batch[len(results):]:
            requeue_or_dlq_failed_batch(
                batch=[job],
                queue_name=queue_name,
                reason="missing_inference_result",
            )

    all_saved = True

    for job, result in zip(batch, results):
        saved = save_result(job, result, queue_name)
        all_saved = all_saved and saved

    return all_saved


