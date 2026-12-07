import logging
import time
from typing import Callable

from app.inference.configs.queue_config import Tier, Queue
from app.inference.models.queue_job_model import QueueJob
from app.shared.metrics import WORKER_BATCH_SIZE, WORKER_BATCH_FLUSH_TOTAL, QUEUE_DEPTH, QUEUE_WAIT_TIME

logger = logging.getLogger(__name__)

def record_batch_metrics(batch: list[QueueJob], tier: Tier, worker_role: str, queue_name: str, flush_reason: str) -> None:
    if not batch:
        return

    record_metric_safely(
        lambda: WORKER_BATCH_SIZE.labels(
            worker_role=worker_role,
            tier=tier,
            queue_name =queue_name,
            flush_reason=flush_reason
        ).observe(len(batch))
    )

    record_metric_safely(
        lambda: WORKER_BATCH_FLUSH_TOTAL.labels(
            worker_role=worker_role,
            tier=tier,
            queue_name =queue_name,
            reason=flush_reason,
        ).inc()
    )

def update_queue_depth_metric(queue_name: Queue, tier: Tier, worker_role: str, queue_depth: int| None ) -> None:
    QUEUE_DEPTH.labels(worker_role=worker_role, tier=tier, queue_name=queue_name).set(queue_depth)

def observe_queue_wait_time(batch: list[QueueJob], tier: Tier, worker_role: str, queue_name: Queue) -> None:
    for job in batch:
        queue_wait = time.time() - job.created_at

        record_metric_safely(
            lambda: QUEUE_WAIT_TIME.labels(
                worker_role=worker_role,
                tier=tier,
                queue_name=queue_name,
            ).observe(queue_wait)
        )

def record_metric_safely(record: Callable[[], None]) -> None:
    try:
        record()
    except Exception:
        logger.exception("Failed to record metric")
