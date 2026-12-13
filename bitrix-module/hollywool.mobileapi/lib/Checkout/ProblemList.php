<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Checkout;

use Bitrix\Main\Error;

final class ProblemList
{
    /**
     * @param Error[] $errors
     * @return list<array{code:string, message:string, details:mixed}>
     */
    public static function fromErrors(array $errors): array
    {
        $out = [];
        foreach ($errors as $e) {
            $out[] = ['code' => (string) $e->getCode(), 'message' => (string) $e->getMessage(), 'details' => $e->getCustomData()];
        }

        return $out;
    }
}
