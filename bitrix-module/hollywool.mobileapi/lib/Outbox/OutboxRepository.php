<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Outbox;

use Bitrix\Main\Type\DateTime;

final class OutboxRepository
{
    /** Rows younger than this are not served yet: lets concurrent transactions commit. */
    public const SETTLE_SECONDS = 5;

    /**
     * @return list<array{id:int,type:string,entityId:int,op:string,changedAt:string}>
     */
    public static function after(int $since, int $limitPlusOne): array
    {
        $settled = (new DateTime())->add('-' . self::SETTLE_SECONDS . ' seconds');
        $rows = OutboxTable::getList([
            'select' => ['ID', 'ENTITY_TYPE', 'ENTITY_ID', 'OP', 'CHANGED_AT'],
            'filter' => ['>ID' => $since, '<CHANGED_AT' => $settled],
            'order' => ['ID' => 'ASC'],
            'limit' => $limitPlusOne,
        ]);
        $out = [];
        while ($r = $rows->fetch()) {
            $out[] = [
                'id' => (int) $r['ID'],
                'type' => (string) $r['ENTITY_TYPE'],
                'entityId' => (int) $r['ENTITY_ID'],
                'op' => (string) $r['OP'],
                'changedAt' => $r['CHANGED_AT'] instanceof DateTime ? $r['CHANGED_AT']->format(\DateTimeInterface::ATOM) : '',
            ];
        }

        return $out;
    }

    public static function maxId(): int
    {
        $row = OutboxTable::getRow(['select' => ['ID'], 'order' => ['ID' => 'DESC']]);

        return (int) ($row['ID'] ?? 0);
    }

    /** Agent: keep 14 days, the BFF never lags that far; older gaps are covered by full reconciliation. */
    public static function cleanupAgent(): string
    {
        try {
            $border = (new DateTime())->add('-14 days');
            $conn = \Bitrix\Main\Application::getConnection();
            $helper = $conn->getSqlHelper();
            $conn->queryExecute(
                'DELETE FROM ' . $helper->quote(OutboxTable::getTableName())
                . ' WHERE CHANGED_AT < ' . $helper->convertToDbDateTime($border) . ' LIMIT 50000'
            );
        } catch (\Throwable) {
        }

        return '\\' . self::class . '::cleanupAgent();';
    }
}
