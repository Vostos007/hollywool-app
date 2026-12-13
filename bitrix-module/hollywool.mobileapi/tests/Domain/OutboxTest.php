<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests\Domain;

use Hollywool\MobileApi\Domain\Outbox\Change;
use Hollywool\MobileApi\Domain\Outbox\ChangesPage;
use Hollywool\MobileApi\Domain\Outbox\RequestDeduplicator;
use PHPUnit\Framework\TestCase;

final class OutboxTest extends TestCase
{
    public function testDeduplicatesWithinRequest(): void
    {
        $d = new RequestDeduplicator();
        self::assertTrue($d->shouldWrite(new Change('element', 5, 'upsert', 'iblock')));
        self::assertFalse($d->shouldWrite(new Change('element', 5, 'upsert', 'price')));
        self::assertTrue($d->shouldWrite(new Change('element', 6, 'upsert', 'price')));
        self::assertTrue($d->shouldWrite(new Change('section', 5, 'upsert', 'iblock')));
    }

    public function testDeleteThenRecreateWritesBoth(): void
    {
        $d = new RequestDeduplicator();
        self::assertTrue($d->shouldWrite(new Change('element', 5, 'upsert', 'iblock')));
        self::assertTrue($d->shouldWrite(new Change('element', 5, 'delete', 'iblock')));
        self::assertTrue($d->shouldWrite(new Change('element', 5, 'upsert', 'iblock')));
        $d->reset();
        self::assertTrue($d->shouldWrite(new Change('element', 5, 'upsert', 'iblock')));
    }

    public function testChangeRejectsGarbage(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        new Change('order', 1, 'upsert', 'x');
    }

    public function testChangeRejectsNonPositiveId(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        new Change('element', 0, 'upsert', 'iblock');
    }

    /**
     * @return list<array{id:int,type:string,entityId:int,op:string,changedAt:string}>
     */
    private static function rows(int ...$ids): array
    {
        return array_values(array_map(static fn (int $id): array => ['id' => $id, 'type' => 'element', 'entityId' => $id * 10, 'op' => 'upsert', 'changedAt' => '2026-12-13T00:00:00+00:00'], $ids));
    }

    public function testPageWithMore(): void
    {
        $p = ChangesPage::fromRows(10, 2, self::rows(11, 12, 15));
        self::assertTrue($p->hasMore);
        self::assertSame(12, $p->nextCursor);
        self::assertCount(2, $p->items);
        self::assertSame('12', $p->toArray()['nextCursor']);
    }

    public function testEmptyPageKeepsCursor(): void
    {
        $p = ChangesPage::fromRows(42, 100, []);
        self::assertFalse($p->hasMore);
        self::assertSame(42, $p->nextCursor);
    }

    public function testLastPage(): void
    {
        $p = ChangesPage::fromRows(0, 5, self::rows(1, 2, 3));
        self::assertFalse($p->hasMore);
        self::assertSame(3, $p->nextCursor);
    }

    public function testRowsAtOrBeforeCursorAreABug(): void
    {
        $this->expectException(\LogicException::class);
        ChangesPage::fromRows(10, 5, self::rows(10, 11));
    }

    public function testLimitIsClamped(): void
    {
        self::assertSame(1, ChangesPage::normalizeLimit(0));
        self::assertSame(1000, ChangesPage::normalizeLimit(1_000_000));
    }
}
