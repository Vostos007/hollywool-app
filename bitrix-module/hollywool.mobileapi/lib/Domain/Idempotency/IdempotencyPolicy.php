<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Idempotency;

/**
 * Protocol (no duplicate orders even if the BFF retries or crashes):
 *  1. INSERT pending record (unique key) in autocommit: concurrent twins get a duplicate-key error -> InProgress.
 *  2. In one DB transaction: save the order, then mark the record done with ORDER_ID and the response.
 *  3. A crash inside step 2 rolls both back, so a pending record without an order is safe to take over after the lease.
 */
final class IdempotencyPolicy
{
    public const LEASE_SECONDS = 120;
    public const RETENTION_SECONDS = 7 * 24 * 3600;

    public static function isValidKey(string $key): bool
    {
        // UUID or any opaque token of safe characters, 16..64 chars
        return (bool) preg_match('/^[A-Za-z0-9_-]{16,64}$/', $key);
    }

    /**
     * Hash of the request body with keys sorted, so key order in JSON does not matter.
     *
     * @param array<mixed> $payload
     */
    public static function requestHash(array $payload): string
    {
        return hash('sha256', json_encode(self::sortKeys($payload), JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR));
    }

    public static function decide(?IdempotencyRecord $existing, string $requestHash, int $now): Decision
    {
        if ($existing === null) {
            return Decision::Proceed;
        }
        if (!hash_equals($existing->requestHash, $requestHash)) {
            return Decision::Mismatch;
        }
        if ($existing->status === IdempotencyRecord::STATUS_DONE) {
            return Decision::Replay;
        }
        if ($existing->orderId === null && $now - $existing->createdAt > self::LEASE_SECONDS) {
            return Decision::TakeOver;
        }

        return Decision::InProgress;
    }

    /**
     * @param array<mixed> $value
     * @return array<mixed>
     */
    private static function sortKeys(array $value): array
    {
        if (!array_is_list($value)) {
            ksort($value, SORT_STRING);
        }
        foreach ($value as $k => $v) {
            if (is_array($v)) {
                $value[$k] = self::sortKeys($v);
            }
        }

        return $value;
    }
}
