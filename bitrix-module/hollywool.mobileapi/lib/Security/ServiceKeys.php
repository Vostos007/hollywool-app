<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Security;

use Bitrix\Main\Config\Configuration;
use Hollywool\MobileApi\Domain\Auth\RequestSignature;

/**
 * Shared secrets of the BFF. Stored ONLY in the site's bitrix/.settings_extra.php
 * (never in the DB, never in this repo):
 *
 *   'hollywool.mobileapi' => ['value' => [
 *       'keys' => ['k2026a' => '<64 hex chars>'],   // several keys = rotation
 *       'allowed_ips' => ['10.0.0.5'],              // optional, empty = any
 *   ]],
 */
final class ServiceKeys
{
    public static function signature(): ?RequestSignature
    {
        $keys = self::config()['keys'] ?? [];
        if (!is_array($keys) || $keys === []) {
            return null;
        }
        try {
            return new RequestSignature($keys);
        } catch (\InvalidArgumentException) {
            return null;
        }
    }

    /** @return list<string> */
    public static function allowedIps(): array
    {
        $ips = self::config()['allowed_ips'] ?? [];

        return is_array($ips) ? array_values(array_filter($ips, 'is_string')) : [];
    }

    /** @return array<string, mixed> */
    private static function config(): array
    {
        $value = Configuration::getValue('hollywool.mobileapi');

        return is_array($value) ? $value : [];
    }
}
