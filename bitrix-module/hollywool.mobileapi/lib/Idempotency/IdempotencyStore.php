<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Idempotency;

use Bitrix\Main\Application;
use Bitrix\Main\DB\SqlQueryException;
use Bitrix\Main\Type\DateTime;
use Hollywool\MobileApi\Domain\Idempotency\IdempotencyPolicy;
use Hollywool\MobileApi\Domain\Idempotency\IdempotencyRecord;

final class IdempotencyStore
{
    public static function find(string $key): ?IdempotencyRecord
    {
        $row = IdempotencyTable::getRow(['filter' => ['=IDEMPOTENCY_KEY' => $key]]);
        if (!$row) {
            return null;
        }

        return new IdempotencyRecord(
            (string) $row['IDEMPOTENCY_KEY'],
            (string) $row['REQUEST_HASH'],
            (string) $row['STATUS'],
            $row['CREATED_AT'] instanceof DateTime ? $row['CREATED_AT']->getTimestamp() : 0,
            $row['ORDER_ID'] !== null ? (int) $row['ORDER_ID'] : null,
            $row['RESPONSE'] !== null ? (string) $row['RESPONSE'] : null
        );
    }

    /** Autocommit insert; false if a twin request inserted it first. */
    public static function tryInsertPending(string $key, string $hash): bool
    {
        $conn = Application::getConnection();
        $h = $conn->getSqlHelper();
        try {
            $conn->queryExecute(
                'INSERT INTO ' . $h->quote(IdempotencyTable::getTableName())
                . ' (IDEMPOTENCY_KEY, REQUEST_HASH, STATUS, CREATED_AT) VALUES ('
                . "'" . $h->forSql($key) . "', '" . $h->forSql($hash) . "', '"
                . IdempotencyRecord::STATUS_PENDING . "', " . $h->getCurrentDateTimeFunction() . ')'
            );
        } catch (SqlQueryException) {
            return false;
        }

        return true;
    }

    /** Re-arm a stale pending record (previous attempt rolled back). Compare-and-set on CREATED_AT. */
    public static function takeOver(IdempotencyRecord $stale): bool
    {
        $conn = Application::getConnection();
        $h = $conn->getSqlHelper();
        $conn->queryExecute(
            'UPDATE ' . $h->quote(IdempotencyTable::getTableName())
            . ' SET CREATED_AT = ' . $h->getCurrentDateTimeFunction()
            . " WHERE IDEMPOTENCY_KEY = '" . $h->forSql($stale->key) . "'"
            . " AND STATUS = '" . IdempotencyRecord::STATUS_PENDING . "' AND ORDER_ID IS NULL"
            . ' AND CREATED_AT = ' . $h->convertToDbDateTime(DateTime::createFromTimestamp($stale->createdAt))
        );

        return $conn->getAffectedRowsCount() === 1;
    }

    /** Must run inside the same transaction as the order save. */
    public static function markDone(string $key, int $orderId, string $responseJson): void
    {
        IdempotencyTable::update($key, [
            'STATUS' => IdempotencyRecord::STATUS_DONE,
            'ORDER_ID' => $orderId,
            'RESPONSE' => $responseJson,
        ]);
    }

    /** Validation failed before anything was saved: free the key so a corrected retry is possible. */
    public static function release(string $key): void
    {
        IdempotencyTable::delete($key);
    }

    public static function cleanupAgent(): string
    {
        try {
            $conn = Application::getConnection();
            $h = $conn->getSqlHelper();
            $border = DateTime::createFromTimestamp(time() - IdempotencyPolicy::RETENTION_SECONDS);
            $conn->queryExecute(
                'DELETE FROM ' . $h->quote(IdempotencyTable::getTableName())
                . ' WHERE CREATED_AT < ' . $h->convertToDbDateTime($border) . ' LIMIT 10000'
            );
        } catch (\Throwable) {
        }

        return '\\' . self::class . '::cleanupAgent();';
    }
}
