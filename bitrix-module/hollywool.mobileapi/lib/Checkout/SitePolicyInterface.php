<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Checkout;

use Bitrix\Main\Result;
use Bitrix\Sale\Order;
use Hollywool\MobileApi\Domain\Checkout\CheckoutRequest;

/**
 * The site's own commercial rules, plugged into the module.
 *
 * The public module knows nothing about the shop's rules (duplicate protection,
 * price checks, coupon rules, bonus limits, gifts, free delivery). The site
 * implements this interface in its private code and registers it in the
 * Bitrix service locator under SERVICE_ID. The same implementation is called
 * by the site's checkout component handlers, so the website and the app run
 * exactly one copy of every rule.
 *
 * Without a registered policy the module refuses to create orders (fail closed).
 */
interface SitePolicyInterface
{
    public const SERVICE_ID = 'hollywool.mobileapi.sitePolicy';

    /**
     * Apply site-specific changes to the not yet saved order before the final
     * calculation: bonus payment, chosen gifts, order source marks, etc.
     */
    public function prepare(Order $order, CheckoutRequest $request): Result;

    /**
     * Validate the fully calculated order. Errors block the order. Called for
     * quotes (errors are shown to the buyer) and again right before saving.
     */
    public function validate(Order $order, CheckoutRequest $request): Result;

    /**
     * Extra data for the quote screen, e.g.
     * ['bonus' => ['available' => 500, 'maxSpend' => 300, 'spend' => 0, 'willEarn' => 42], 'gifts' => [...]].
     *
     * @return array<string, mixed>
     */
    public function describe(Order $order, CheckoutRequest $request): array;
}
