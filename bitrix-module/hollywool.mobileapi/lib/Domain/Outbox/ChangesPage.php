<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Outbox;

/**
 * Cursor page over the outbox. Cursor = last outbox row id the client has seen.
 *
 * Auto-increment ids can become visible out of order when two transactions
 * commit in a different order than they got ids. The repository therefore
 * returns only rows older than a short "settle" delay, and the page never
 * jumps over a gap that is younger than that delay.
 */
final class ChangesPage
{
    public const MAX_LIMIT = 1000;

    /**
     * @param list<array{id:int,type:string,entityId:int,op:string,changedAt:string}> $items
     */
    private function __construct(
        public readonly array $items,
        public readonly int $nextCursor,
        public readonly bool $hasMore
    ) {
    }

    public static function normalizeLimit(int $limit): int
    {
        return max(1, min(self::MAX_LIMIT, $limit));
    }

    /**
     * @param list<array{id:int,type:string,entityId:int,op:string,changedAt:string}> $rows rows with id > $since, ascending, at most $limit + 1
     */
    public static function fromRows(int $since, int $limit, array $rows): self
    {
        $limit = self::normalizeLimit($limit);
        $hasMore = count($rows) > $limit;
        $items = array_slice($rows, 0, $limit);
        $prev = $since;
        foreach ($items as $row) {
            if ($row['id'] <= $prev) {
                throw new \LogicException('Rows must be strictly ascending and newer than the cursor');
            }
            $prev = $row['id'];
        }

        return new self($items, $items === [] ? $since : $items[count($items) - 1]['id'], $hasMore);
    }

    /**
     * @return array{items: list<array{id:int,type:string,entityId:int,op:string,changedAt:string}>, nextCursor: string, hasMore: bool}
     */
    public function toArray(): array
    {
        return [
            'items' => $this->items,
            'nextCursor' => (string) $this->nextCursor,
            'hasMore' => $this->hasMore,
        ];
    }
}
