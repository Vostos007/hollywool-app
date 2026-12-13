<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Idempotency;

use Bitrix\Main\ORM\Data\DataManager;
use Bitrix\Main\ORM\Fields\DatetimeField;
use Bitrix\Main\ORM\Fields\IntegerField;
use Bitrix\Main\ORM\Fields\StringField;
use Bitrix\Main\ORM\Fields\TextField;

final class IdempotencyTable extends DataManager
{
    public static function getTableName(): string
    {
        return 'hw_mobileapi_idempotency';
    }

    public static function getMap(): array
    {
        return [
            (new StringField('IDEMPOTENCY_KEY'))->configurePrimary()->configureSize(64),
            (new StringField('REQUEST_HASH'))->configureRequired()->configureSize(64),
            (new StringField('STATUS'))->configureRequired()->configureSize(8),
            (new IntegerField('ORDER_ID'))->configureNullable(),
            (new TextField('RESPONSE'))->configureNullable(),
            (new DatetimeField('CREATED_AT'))->configureRequired(),
        ];
    }
}
