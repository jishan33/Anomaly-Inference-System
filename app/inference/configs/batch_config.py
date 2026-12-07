from typing import List, NamedTuple, Tuple

# -------------------------------------------------------------------------
# Batch Configurations & Thresholds
# -------------------------------------------------------------------------
# 1. define a clear schema for what the configuration represents
class BatchConfig(NamedTuple):
    max_batch_size: int
    max_wait_time: float

# 2. decouple the thresholds from the logic.
# Ordered from the highest threshold to lowest for easy fallback logic.
BATCH_THRESHOLDS: List[Tuple[int, BatchConfig]] = [
    (3000, BatchConfig(2048, 0.25)),
    (1500, BatchConfig(1024, 0.2)),
    (1000, BatchConfig(512, 0.175)),
    (600, BatchConfig(256, 0.15)),
    (400, BatchConfig(128, 0.125)),
    (200, BatchConfig(64, 0.10)),
    (90, BatchConfig(32, 0.07)),
    (25, BatchConfig(16, 0.05)),
    (5, BatchConfig(8, 0.025)),
    (0, BatchConfig(2, 0.015))
]

# Decreasing ration adjustments during VIP queue surges
RATIO_THRESHOLDS: List[Tuple[int, float]] = [
    (2000, 0.1),
    (1000, 0.2),
    (800, 0.3),
    (600, 0.5),
    (300, 0.6),
    (100, 0.8),
    (0, 1.0)
]