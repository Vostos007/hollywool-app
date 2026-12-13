<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Outbox;

use Bitrix\Main\ORM\Data\DataManager;
use Bitrix\Main\ORM\Fields\DatetimeField;
use Bitrix\Main\ORM\Fields\IntegerField;
use Bitrix\Main\ORM\Fields\StringField;

/**
 * hw_mobileapi_outbox: only {type, id, op}, never data. ID is the sync cursor.
 */
final class OutboxTable extends DataManager
{
    public static function getTableName(): string
    {
        return 'hw_mobileapi_outbox';
    }

    public static function getMap(): array
    {
        return [
            (new IntegerField('ID'))->configurePrimary()->configureAutocomplete(),
            (new StringField('ENTITY_TYPE'))->configureRequired()->configureSize(16),
            (new IntegerField('ENTITY_ID'))->configureRequired(),
            (new StringField('OP'))->configureRequired()->configureSize(8),
            (new StringField('REASON'))->configureSize(16),
            (new DatetimeField('CHANGED_AT'))->configureRequired(),
        ];
    }
}
