<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests\Domain;

use Hollywool\MobileApi\Domain\Idempotency\Decision;
use Hollywool\MobileApi\Domain\Idempotency\IdempotencyPolicy;
use Hollywool\MobileApi\Domain\Idempotency\IdempotencyRecord;
use PHPUnit\Framework\TestCase;

final class IdempotencyPolicyTest extends TestCase
{
    private const NOW = 1_800_000_000;

    public function testNewKeyProceeds(): void
    {
        self::assertSame(Decision::Proceed, IdempotencyPolicy::decide(null, 'h', self::NOW));
    }

    public function testDoneSameBodyReplays(): void
    {
        $r = new IdempotencyRecord('k', 'h', IdempotencyRecord::STATUS_DONE, self::NOW - 5, 77, '{"orderId":77}');
        self::assertSame(Decision::Replay, IdempotencyPolicy::decide($r, 'h', self::NOW));
    }

    public function testDifferentBodyIsMismatchEvenWhenDone(): void
    {
        $r = new IdempotencyRecord('k', 'h', IdempotencyRecord::STATUS_DONE, self::NOW - 5, 77, '{}');
        self::assertSame(Decision::Mismatch, IdempotencyPolicy::decide($r, 'other', self::NOW));
    }

    public function testFreshPendingIsInProgress(): void
    {
        $r = new IdempotencyRecord('k', 'h', IdempotencyRecord::STATUS_PENDING, self::NOW - 10);
        self::assertSame(Decision::InProgress, IdempotencyPolicy::decide($r, 'h', self::NOW));
    }

    public function testStalePendingWithoutOrderIsTakenOver(): void
    {
        $r = new IdempotencyRecord('k', 'h', IdempotencyRecord::STATUS_PENDING, self::NOW - IdempotencyPolicy::LEASE_SECONDS - 1);
        self::assertSame(Decision::TakeOver, IdempotencyPolicy::decide($r, 'h', self::NOW));
    }

    public function testStalePendingWithOrderIsNeverTakenOver(): void
    {
        // cannot happen with the transactional protocol, but must never create a second order
        $r = new IdempotencyRecord('k', 'h', IdempotencyRecord::STATUS_PENDING, self::NOW - 10_000, 77);
        self::assertSame(Decision::InProgress, IdempotencyPolicy::decide($r, 'h', self::NOW));
    }

    public function testRequestHashIgnoresKeyOrderButNotListOrder(): void
    {
        $a = IdempotencyPolicy::requestHash(['b' => 1, 'a' => ['y' => 2, 'x' => 1], 'l' => [1, 2]]);
        $b = IdempotencyPolicy::requestHash(['a' => ['x' => 1, 'y' => 2], 'l' => [1, 2], 'b' => 1]);
        $c = IdempotencyPolicy::requestHash(['a' => ['x' => 1, 'y' => 2], 'l' => [2, 1], 'b' => 1]);
        self::assertSame($a, $b);
        self::assertNotSame($a, $c);
    }

    public function testKeyFormat(): void
    {
        self::assertTrue(IdempotencyPolicy::isValidKey('3f2c1c1e-8a7b-4c1d-9e0f-1a2b3c4d5e6f'));
        self::assertFalse(IdempotencyPolicy::isValidKey('short'));
        self::assertFalse(IdempotencyPolicy::isValidKey(str_repeat('a', 65)));
        self::assertFalse(IdempotencyPolicy::isValidKey("abcdefghijklmnop'; DROP"));
    }
}
