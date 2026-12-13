<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Outbox;

use Bitrix\Main\Application;
use Bitrix\Main\Type\DateTime;
use Hollywool\MobileApi\Domain\Outbox\Change;
use Hollywool\MobileApi\Domain\Outbox\RequestDeduplicator;

/**
 * Writes outbox rows on the same DB connection as the catalog save, so a
 * rolled-back save also rolls back its outbox row. Never throws: a failure to
 * record a change must not break a manager's save or a МойСклад import; the
 * nightly reconciliation in the BFF catches anything missed.
 */
final class OutboxWriter
{
    private static ?RequestDeduplicator $dedup = null;

    public static function record(Change $change): void
    {
        try {
            self::$dedup ??= new RequestDeduplicator();
            if (!self::$dedup->shouldWrite($change)) {
                return;
            }
            OutboxTable::add([
                'ENTITY_TYPE' => $change->type,
                'ENTITY_ID' => $change->id,
                'OP' => $change->op,
                'REASON' => $change->reason,
                'CHANGED_AT' => new DateTime(),
            ]);
        } catch (\Throwable $e) {
            self::log($e);
        }
    }

    /** For long-running CLI imports: forget what was already written in this process. */
    public static function resetRequestState(): void
    {
        self::$dedup?->reset();
    }

    private static function log(\Throwable $e): void
    {
        try {
            Application::getInstance()->getExceptionHandler()->writeToLog($e);
        } catch (\Throwable) {
            // nothing else we can do without risking the caller's save
        }
    }
}
