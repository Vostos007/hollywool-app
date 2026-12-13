<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\User;

use Hollywool\MobileApi\Domain\Checkout\ValidationException;

/**
 * Input of auth.sendCode. The BFF generates, stores, rate-limits and checks
 * the code; the module only delivers it through the site's mail.
 */
final class LoginCodeMail
{
    public const EVENT_NAME = 'HW_MOBILE_LOGIN_CODE';

    private function __construct(
        public readonly string $email,
        public readonly string $code,
        public readonly int $ttlMinutes
    ) {
    }

    /** @param array<string, mixed> $in */
    public static function fromArray(array $in): self
    {
        $e = [];
        $email = is_string($in['email'] ?? null) ? ResolveRequest::normalizeEmail($in['email']) : null;
        if ($email === null) {
            $e['email'] = 'invalid';
        }
        $code = $in['code'] ?? null;
        if (!is_string($code) || !preg_match('/^[0-9]{4,8}$/', $code)) {
            $e['code'] = 'digits_4_8';
        }
        $ttl = $in['ttlMinutes'] ?? null;
        if (!is_int($ttl) || $ttl < 1 || $ttl > 30) {
            $e['ttlMinutes'] = 'out_of_range_1_30';
        }
        if ($e !== []) {
            throw new ValidationException($e);
        }

        return new self((string) $email, (string) $code, (int) $ttl);
    }

    /** @return array<string, string> fields of the Bitrix mail event */
    public function fields(): array
    {
        return ['EMAIL_TO' => $this->email, 'CODE' => $this->code, 'TTL_MINUTES' => (string) $this->ttlMinutes];
    }
}
