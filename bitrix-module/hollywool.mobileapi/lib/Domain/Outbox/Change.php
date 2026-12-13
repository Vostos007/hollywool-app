<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Outbox;

/**
 * One catalog change as the BFF sees it: only type, id and operation.
 * The BFF re-reads the entity itself, so the outbox never carries data.
 */
final class Change
{
    public const TYPE_ELEMENT = 'element';   // product or offer (iblock element)
    public const TYPE_SECTION = 'section';

    public const OP_UPSERT = 'upsert';
    public const OP_DELETE = 'delete';

    private const TYPES = [self::TYPE_ELEMENT, self::TYPE_SECTION];
    private const OPS = [self::OP_UPSERT, self::OP_DELETE];

    public function __construct(
        public readonly string $type,
        public readonly int $id,
        public readonly string $op,
        public readonly string $reason
    ) {
        if (!in_array($type, self::TYPES, true)) {
            throw new \InvalidArgumentException('Unknown change type: ' . $type);
        }
        if (!in_array($op, self::OPS, true)) {
            throw new \InvalidArgumentException('Unknown change op: ' . $op);
        }
        if ($id <= 0) {
            throw new \InvalidArgumentException('Entity id must be positive');
        }
        if (!preg_match('/^[a-z_]{1,16}$/', $reason)) {
            throw new \InvalidArgumentException('Bad reason');
        }
    }

    public function key(): string
    {
        return $this->type . ':' . $this->id;
    }
}
