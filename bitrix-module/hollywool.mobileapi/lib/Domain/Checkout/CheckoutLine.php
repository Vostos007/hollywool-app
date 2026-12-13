<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Checkout;

final class CheckoutLine
{
    public function __construct(
        /** Iblock element id of the sellable item (colour offer or simple product). */
        public readonly int $productId,
        public readonly int $quantity
    ) {
    }
}
