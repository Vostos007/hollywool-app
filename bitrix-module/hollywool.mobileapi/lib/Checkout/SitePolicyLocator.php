<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Checkout;

use Bitrix\Main\DI\ServiceLocator;

final class SitePolicyLocator
{
    public static function find(): ?SitePolicyInterface
    {
        $locator = ServiceLocator::getInstance();
        if (!$locator->has(SitePolicyInterface::SERVICE_ID)) {
            return null;
        }
        $policy = $locator->get(SitePolicyInterface::SERVICE_ID);

        return $policy instanceof SitePolicyInterface ? $policy : null;
    }
}
