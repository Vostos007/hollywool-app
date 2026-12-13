<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Checkout;

final class ValidationException extends \InvalidArgumentException
{
    /**
     * @param array<string, string> $errors field path => error code
     */
    public function __construct(public readonly array $errors)
    {
        parent::__construct('Invalid checkout request: ' . implode(', ', array_keys($errors)));
    }
}
