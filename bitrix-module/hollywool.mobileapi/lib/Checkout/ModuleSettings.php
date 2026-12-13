<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Checkout;

use Bitrix\Main\Config\Option;

/**
 * Non-secret settings, stored as module options (b_option), set per stand by the private deploy.
 */
final class ModuleSettings
{
    public const MODULE_ID = 'hollywool.mobileapi';

    public static function siteId(): string
    {
        return (string) Option::get(self::MODULE_ID, 'site_id', 's1');
    }

    public static function personTypeId(): int
    {
        return (int) Option::get(self::MODULE_ID, 'person_type_id', '1');
    }

    /** Public payment page of the site, Bitrix sale.order.payment; ORDER_ID, PAYMENT_ID and HASH are appended. */
    public static function paymentPath(): string
    {
        return (string) Option::get(self::MODULE_ID, 'payment_path', '/personal/order/payment/');
    }

    /** "Y" only on a stand where the site policy is intentionally absent (never on production). */
    public static function allowWithoutPolicy(): bool
    {
        return Option::get(self::MODULE_ID, 'allow_without_policy', 'N') === 'Y';
    }
}
