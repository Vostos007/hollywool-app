<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Idempotency;

final class IdempotencyRecord
{
    public const STATUS_PENDING = 'pending';
    public const STATUS_DONE = 'done';

    public function __construct(
        public readonly string $key,
        public readonly string $requestHash,
        public readonly string $status,
        public readonly int $createdAt,
        public readonly ?int $orderId = null,
        public readonly ?string $response = null
    ) {
    }
}
