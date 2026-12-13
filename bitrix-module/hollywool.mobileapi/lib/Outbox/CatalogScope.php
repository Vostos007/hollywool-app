<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Outbox;

use Bitrix\Main\Loader;

/**
 * Which iblocks are "the catalog": every iblock registered as a trade catalog
 * (products) and its SKU iblock (colour offers). Detected, not configured.
 */
final class CatalogScope
{
    /** @var array<int, true>|null */
    private static ?array $iblockIds = null;

    public static function isCatalogIblock(int $iblockId): bool
    {
        return $iblockId > 0 && isset(self::iblockIds()[$iblockId]);
    }

    /** @return array<int, true> */
    private static function iblockIds(): array
    {
        if (self::$iblockIds !== null) {
            return self::$iblockIds;
        }
        $ids = [];
        if (Loader::includeModule('catalog')) {
            $rows = \Bitrix\Catalog\CatalogIblockTable::getList([
                'select' => ['IBLOCK_ID', 'PRODUCT_IBLOCK_ID'],
                'cache' => ['ttl' => 3600],
            ]);
            while ($row = $rows->fetch()) {
                foreach (['IBLOCK_ID', 'PRODUCT_IBLOCK_ID'] as $f) {
                    if ((int) $row[$f] > 0) {
                        $ids[(int) $row[$f]] = true;
                    }
                }
            }
        }

        return self::$iblockIds = $ids;
    }
}
