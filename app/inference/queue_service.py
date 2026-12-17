
import json
import logging
import random
import time
import uuid

from app.api.models.transaction import Transaction
from app.inference.dead_letter_queue import move_to_dlq
from app.shared.queue_job_utils import build_job_result, get_queue_limit
from app.shared.metric_utils import record_metric_safely
from app.inference.models.risk_summary_model import RiskSummaryResponse
from app.inference.models.prediction_model import PredictionResult
from app.inference.models.queue_job_model import QueueJob, RedisUnavailableError, QueueFullError
from app.inference.configs.queue_config import get_queue_name, Queue, Tier, \
    QueueType, MAX_JOB_RETRIES
from app.shared.metrics import QUEUE_INGRESS_TOTAL, REDIS_OPERATION_FAILURES_TOTAL, PROCESSED_REQUESTS, \
    JOB_PROCESSING_LATENCY, LOAD_SHED_REQUESTS_TOTAL
from app.shared.redis import redis_circuit_breaker, redis_client

logger = logging.getLogger(__name__)

def get_queue_depth(queue_name: Queue) -> int|None:
    try:
        queue_depth: int = redis_circuit_breaker.call(
            lambda: redis_client.llen(queue_name),
            operation_name=f"redis_llen_{queue_name}"
        )
        return queue_depth

    except Exception as e:
        record_metric_safely(
            lambda: REDIS_OPERATION_FAILURES_TOTAL.labels(
                operation=f"redis_llen_{queue_name}",
                queue_name=queue_name
            ).inc())

        logger.exception("Redis unavailable for LLEN operation on %s: %s", queue_name, e)
        return None

def _verify_queue_availability(queue_name: Queue, tier: Tier):
    queue_depth = get_queue_depth(queue_name)

    if queue_depth is None:
        raise  RedisUnavailableError(
            f"Could not verify queue availability because Redis is unavailable. queue={queue_name}"
        )

    queue_limit = get_queue_limit(tier)

    if queue_depth >= queue_limit:
        record_metric_safely(lambda: LOAD_SHED_REQUESTS_TOTAL.labels(tier=tier, reason=f"{queue_name}_depth_exceeded").inc())

        raise QueueFullError(f"{queue_name} max load reached. depth={queue_depth}, limit={queue_limit}")

def enqueue_job(queue_type: QueueType, request: Transaction) -> QueueJob:
    tier : Tier = random.choice((Tier.VIP, Tier.FREE))
    queue_name = get_queue_name(queue_type, tier)

    _verify_queue_availability(queue_name, tier)

    job = QueueJob(
        job_id = str(uuid.uuid4()),
        request= request,
        created_at= time.time(),
        tier= tier,
        queue_type= queue_type,
        retry_count= 0
    )

    try:
        redis_circuit_breaker.call(
            lambda : redis_client.rpush(queue_name,job.model_dump_json()),
            operation_name="redis_enqueue"
        )

    except Exception as e:
        record_metric_safely(
            lambda: REDIS_OPERATION_FAILURES_TOTAL.labels(
                operation=f"redis_enqueue_{queue_name}", queue_name=queue_name).inc()
        )
        logger.exception(f'redis unavailable during enqueue {queue_name} job: {e}')

        raise RedisUnavailableError(
            f"Failed to enqueue {queue_name} job because Redis is unavailable."
        ) from e

    else:
        record_metric_safely(
            lambda: QUEUE_INGRESS_TOTAL.labels(
                queue_name=queue_name,
                tier= tier,
                queue_type= queue_type,
            ).inc()
        )

    return job

def save_result(job: QueueJob, result: PredictionResult | RiskSummaryResponse, queue_name: Queue) -> bool:
    try:
        job_result: dict = build_job_result(job, result)
        payload = json.dumps(job_result)

        redis_circuit_breaker.call(
            lambda: redis_client.set(
                name=f"job_result:{job.job_id}",
                value=payload,
                ex= 86400 # 24 hrs
            ),
            operation_name="redis_set_result",
        )

    except Exception as e:
        requeue_or_dlq_failed_batch([job], queue_name, "failed_to_save_result")

        record_metric_safely(
            lambda: REDIS_OPERATION_FAILURES_TOTAL.labels(operation="redis_set_result", queue_name=queue_name).inc()
        )

        logger.error("Redis unavailable during set_result for job %s: %s", job.job_id, e)
        return False

    else:
        duration_seconds = time.time() - job.created_at
        record_metric_safely(
            lambda: JOB_PROCESSING_LATENCY.labels(
            tier=job.tier,
            queue_name=queue_name,
            ).observe(duration_seconds)
        )

        record_metric_safely(
            lambda: PROCESSED_REQUESTS.labels(
                tier=job.tier,
                queue_type=job.queue_type,
            ).inc()
        )
        return True

def requeue_or_dlq_failed_batch(batch: list[QueueJob], queue_name: Queue, reason: str) -> None:
    for job in batch:
        job.retry_count += 1

        if job.retry_count >= MAX_JOB_RETRIES:
            move_to_dlq(job.model_dump_json(), reason, queue_name)

        try:
            redis_circuit_breaker.call(
                lambda: redis_client.rpush(queue_name, job.model_dump_json()),
                operation_name="redis_requeue",
            )

        except Exception as requeue_error:
            record_metric_safely(
                lambda: REDIS_OPERATION_FAILURES_TOTAL.labels(operation="redis_requeue", queue_name=queue_name).inc()
            )

            logger.exception(
                "Failed to requeue job %s: %s",
                job.job_id,
                requeue_error,
            )