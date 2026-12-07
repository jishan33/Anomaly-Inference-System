import json
import logging
import time

from app.inference.configs.queue_config import RawJob, Queue, DEAD_LETTER_QUEUE
from app.inference.models.queue_job_model import DlqPayload
from app.shared.metric_utils import record_metric_safely
from app.shared.metrics import DEAD_LETTER_QUEUE_PUSH_ATTEMPTS_TOTAL, DLQ_PUSH_FAILURE_TOTAL, \
    REDIS_OPERATION_FAILURES_TOTAL, DEAD_LETTER_QUEUE_JOBS_TOTAL
from app.shared.redis import redis_circuit_breaker, redis_client

logger = logging.getLogger(__name__)

def move_to_dlq(raw_job: RawJob, reason: str, source_queue: Queue) -> bool:
    dlq_payload = DlqPayload(
        raw_job= raw_job.decode() if isinstance(raw_job, bytes) else raw_job,
        source_queue = source_queue,
        reason= reason,
        failed_at= time.time()
    )

    record_metric_safely(
        lambda: DEAD_LETTER_QUEUE_PUSH_ATTEMPTS_TOTAL.labels(reason=reason, source_queue=source_queue).inc()
    )

    try:
        redis_circuit_breaker.call(
            lambda : redis_client.rpush(DEAD_LETTER_QUEUE, json.dumps(dlq_payload)),
            operation_name= "redis_dlq_push"
        )

    except Exception as e:
        record_metric_safely(lambda: DLQ_PUSH_FAILURE_TOTAL.labels(reason=reason, source_queue=source_queue).inc())
        record_metric_safely(
            lambda: REDIS_OPERATION_FAILURES_TOTAL.labels(operation="redis_dlq_push", queue_name=source_queue).inc()
        )

        logger.exception(
            f"CRITICAL: failed to move {source_queue} job to DLQ. "
            f"reason={reason}, error={e}, raw_job={raw_job}"
        )
        return False

    else:
        record_metric_safely(lambda: DEAD_LETTER_QUEUE_JOBS_TOTAL.labels(reason=reason, source_queue=source_queue).inc())
        logger.info(f"Moved {source_queue} job to DLQ. reason={reason}")
        return True
