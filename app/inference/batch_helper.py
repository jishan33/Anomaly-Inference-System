import json
from typing import Optional

from app.api.models.transaction import Transaction
from app.inference.clients.triton_client import process_anomaly_detection
from app.inference.clients.vllm_client import create_vllm_client, generate_risk_summaries

from app.inference.configs.queue_config import OptionalRawJob, Queue, MAX_JOB_RETRIES, Tier
from app.inference.models.prediction_model import PredictionResult
from app.inference.models.risk_summary_model import RiskSummaryResponse
from app.inference.queue_service import get_queue_depth
from app.shared.metric_utils import update_queue_depth_metric
from app.shared.queue_job_utils import logger, is_job_expired
from app.inference.models.queue_job_model import QueueJob
from app.inference.dead_letter_queue import move_to_dlq


def parse_raw_job(raw_job: OptionalRawJob, queue_name: Queue) -> Optional[QueueJob]:
    try:
        return QueueJob.model_validate_json(raw_job)
    except (json.JSONDecodeError, TypeError, ValueError) as e:
        move_to_dlq(raw_job, "invalid_job_payload", queue_name)
        logger.warning("Failed to parse job from %s: %s", queue_name, e)
        return None

def should_drop_job(job: QueueJob, raw_job: OptionalRawJob, queue_name: Queue) -> bool:
    if is_job_expired(job, queue_name):
        move_to_dlq(raw_job, "job_expired", queue_name)
        return True

    if job.retry_count >= MAX_JOB_RETRIES:
        move_to_dlq(raw_job, "max_retries_exceeded", queue_name)
        return True

    return False


def record_queue_depth_metric(queue_name: Queue, tier: Tier, worker_role: str)-> None:
    queue_depth: int | None = get_queue_depth(queue_name)

    update_queue_depth_metric(
        queue_name=queue_name,
        tier=tier,
        worker_role=worker_role,
        queue_depth=queue_depth
    )


async def _determine_workload_processor(queue_name: Queue, transactions_with_job_ids: list[tuple[Transaction, str]], tier:Tier) -> list[PredictionResult] | list[RiskSummaryResponse]:
    if queue_name in (Queue.ANOMALY_PREDICT_VIP_QUEUE, Queue.ANOMALY_PREDICT_FREE_QUEUE):
        return process_anomaly_detection(transactions_with_job_ids, tier, queue_name)

    if queue_name in (Queue.RISK_SUMMARY_VIP_QUEUE, Queue.RISK_SUMMARY_FREE_QUEUE):
        clent = create_vllm_client()
        return await generate_risk_summaries(clent, transactions_with_job_ids)

    raise RuntimeError(f"No workload processor for queue {queue_name!r}")
