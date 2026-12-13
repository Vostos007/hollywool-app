<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Outbox;

use Bitrix\Main\Event;
use Hollywool\MobileApi\Domain\Outbox\Change;

/**
 * Light handlers on catalog changes. Each one only checks that the operation
 * succeeded and that the entity belongs to the catalog, then records {type, id, op}.
 * Registered by install/index.php (see self::registrations()).
 *
 * Both legacy (CCatalogProduct/CPrice/CIBlockElement) and D7 model events are
 * subscribed: importers on the site use both APIs, duplicates are collapsed by
 * the per-request deduplicator.
 */
final class EventHandlers
{
    /**
     * @return list<array{0:string,1:string,2:string}> [fromModule, event, method]
     */
    public static function registrations(): array
    {
        return [
            ['iblock', 'OnAfterIBlockElementAdd', 'onElementAddOrUpdate'],
            ['iblock', 'OnAfterIBlockElementUpdate', 'onElementAddOrUpdate'],
            ['iblock', 'OnAfterIBlockElementDelete', 'onElementDelete'],
            ['iblock', 'OnAfterIBlockElementSetPropertyValues', 'onPropertyValues'],
            ['iblock', 'OnAfterIBlockElementSetPropertyValuesEx', 'onPropertyValues'],
            ['iblock', 'OnAfterIBlockSectionAdd', 'onSectionAddOrUpdate'],
            ['iblock', 'OnAfterIBlockSectionUpdate', 'onSectionAddOrUpdate'],
            ['iblock', 'OnAfterIBlockSectionDelete', 'onSectionDelete'],
            // legacy catalog API
            ['catalog', 'OnProductAdd', 'onProductLegacy'],
            ['catalog', 'OnProductUpdate', 'onProductLegacy'],
            ['catalog', 'OnPriceAdd', 'onPriceLegacy'],
            ['catalog', 'OnPriceUpdate', 'onPriceLegacy'],
            ['catalog', 'OnBeforePriceDelete', 'onPriceDeleteLegacy'],
            ['catalog', 'OnStoreProductAdd', 'onStoreProductLegacy'],
            ['catalog', 'OnStoreProductUpdate', 'onStoreProductLegacy'],
            // D7 catalog models
            ['catalog', 'Bitrix\\Catalog\\Model\\Product::OnAfterAdd', 'onProductModel'],
            ['catalog', 'Bitrix\\Catalog\\Model\\Product::OnAfterUpdate', 'onProductModel'],
            ['catalog', 'Bitrix\\Catalog\\Model\\Price::OnAfterAdd', 'onPriceModel'],
            ['catalog', 'Bitrix\\Catalog\\Model\\Price::OnAfterUpdate', 'onPriceModel'],
            ['catalog', 'Bitrix\\Catalog\\Model\\Price::OnDelete', 'onPriceModel'],
        ];
    }

    /** @param array<string, mixed> $fields */
    public static function onElementAddOrUpdate(&$fields): void
    {
        $id = (int) ($fields['ID'] ?? 0);
        if (empty($fields['RESULT']) || $id <= 0) {
            return;
        }
        $iblockId = (int) ($fields['IBLOCK_ID'] ?? 0);
        if ($iblockId === 0) {
            $iblockId = (int) \CIBlockElement::GetIBlockByID($id);
        }
        if (CatalogScope::isCatalogIblock($iblockId)) {
            OutboxWriter::record(new Change(Change::TYPE_ELEMENT, $id, Change::OP_UPSERT, 'iblock'));
        }
    }

    /** @param array<string, mixed> $fields */
    public static function onElementDelete($fields): void
    {
        $id = (int) ($fields['ID'] ?? 0);
        if ($id > 0 && CatalogScope::isCatalogIblock((int) ($fields['IBLOCK_ID'] ?? 0))) {
            OutboxWriter::record(new Change(Change::TYPE_ELEMENT, $id, Change::OP_DELETE, 'iblock'));
        }
    }

    public static function onPropertyValues($elementId, $iblockId = 0): void
    {
        $id = (int) $elementId;
        if ($id > 0 && CatalogScope::isCatalogIblock((int) $iblockId)) {
            OutboxWriter::record(new Change(Change::TYPE_ELEMENT, $id, Change::OP_UPSERT, 'property'));
        }
    }

    /** @param array<string, mixed> $fields */
    public static function onSectionAddOrUpdate(&$fields): void
    {
        $id = (int) ($fields['ID'] ?? 0);
        if (!empty($fields['RESULT']) && $id > 0 && CatalogScope::isCatalogIblock((int) ($fields['IBLOCK_ID'] ?? 0))) {
            OutboxWriter::record(new Change(Change::TYPE_SECTION, $id, Change::OP_UPSERT, 'iblock'));
        }
    }

    /** @param array<string, mixed> $fields */
    public static function onSectionDelete($fields): void
    {
        $id = (int) ($fields['ID'] ?? 0);
        if ($id > 0 && CatalogScope::isCatalogIblock((int) ($fields['IBLOCK_ID'] ?? 0))) {
            OutboxWriter::record(new Change(Change::TYPE_SECTION, $id, Change::OP_DELETE, 'iblock'));
        }
    }

    /** CCatalogProduct: ($id, $fields). The product id is the element id. */
    public static function onProductLegacy($id, $fields = []): void
    {
        self::elementChanged((int) $id, 'stock');
    }

    /** CPrice add/update: ($priceId, $fields). */
    public static function onPriceLegacy($priceId, $fields = []): void
    {
        $productId = is_array($fields) ? (int) ($fields['PRODUCT_ID'] ?? 0) : 0;
        if ($productId <= 0) {
            $productId = self::productIdByPrice((int) $priceId);
        }
        self::elementChanged($productId, 'price');
    }

    public static function onPriceDeleteLegacy($priceId): void
    {
        self::elementChanged(self::productIdByPrice((int) $priceId), 'price');
    }

    /** CCatalogStoreProduct add/update: ($id, $fields) with PRODUCT_ID in fields. */
    public static function onStoreProductLegacy($id, $fields = []): void
    {
        $productId = is_array($fields) ? (int) ($fields['PRODUCT_ID'] ?? 0) : 0;
        if ($productId <= 0 && (int) $id > 0 && class_exists(\Bitrix\Catalog\StoreProductTable::class)) {
            $row = \Bitrix\Catalog\StoreProductTable::getRow(['select' => ['PRODUCT_ID'], 'filter' => ['=ID' => (int) $id]]);
            $productId = (int) ($row['PRODUCT_ID'] ?? 0);
        }
        self::elementChanged($productId, 'stock');
    }

    public static function onProductModel(Event $event): void
    {
        $id = $event->getParameter('id');
        self::elementChanged(is_array($id) ? (int) ($id['ID'] ?? 0) : (int) $id, 'stock');
    }

    public static function onPriceModel(Event $event): void
    {
        $fields = (array) $event->getParameter('fields');
        $productId = (int) ($fields['PRODUCT_ID'] ?? 0);
        if ($productId <= 0) {
            $id = $event->getParameter('id');
            $productId = self::productIdByPrice(is_array($id) ? (int) ($id['ID'] ?? 0) : (int) $id);
        }
        self::elementChanged($productId, 'price');
    }

    private static function elementChanged(int $elementId, string $reason): void
    {
        if ($elementId > 0) {
            // prices and stock exist only for catalog items, no iblock check needed
            OutboxWriter::record(new Change(Change::TYPE_ELEMENT, $elementId, Change::OP_UPSERT, $reason));
        }
    }

    private static function productIdByPrice(int $priceId): int
    {
        if ($priceId <= 0 || !class_exists(\Bitrix\Catalog\PriceTable::class)) {
            return 0;
        }
        try {
            $row = \Bitrix\Catalog\PriceTable::getRow(['select' => ['PRODUCT_ID'], 'filter' => ['=ID' => $priceId]]);
        } catch (\Throwable) {
            return 0;
        }

        return (int) ($row['PRODUCT_ID'] ?? 0);
    }
}
