<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Outbox;

/**
 * One save of a product fires many events (element, properties, prices, stock).
 * Within one PHP request we write one outbox row per entity and operation.
 * A delete followed by a re-create of the same id writes both rows, in order.
 */
final class RequestDeduplicator
{
    /** @var array<string, string> entity key => last written op */
    private array $lastOp = [];

    public function shouldWrite(Change $change): bool
    {
        $key = $change->key();
        if (($this->lastOp[$key] ?? null) === $change->op) {
            return false;
        }
        $this->lastOp[$key] = $change->op;

        return true;
    }

    public function reset(): void
    {
        $this->lastOp = [];
    }
}
