<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\User;

use Hollywool\MobileApi\Domain\Checkout\ValidationException;

/**
 * "Find or create the site buyer for an e-mail the BFF has already verified
 * (one-time code or Sber ID)". Validation only, no Bitrix.
 */
final class ResolveRequest
{
    private function __construct(
        public readonly string $email,
        public readonly ?string $name,
        public readonly ?string $phone
    ) {
    }

    /** @param array<string, mixed> $in */
    public static function fromArray(array $in): self
    {
        $e = [];
        $email = $in['email'] ?? null;
        $email = is_string($email) ? self::normalizeEmail($email) : null;
        if ($email === null) {
            $e['email'] = 'invalid';
        }
        $name = $in['name'] ?? null;
        if ($name !== null) {
            $name = is_string($name) ? trim($name) : false;
            if ($name === '') {
                $name = null;
            } elseif ($name === false || mb_strlen($name) > 100 || !preg_match('/^[^\x00-\x1F<>"]+$/u', $name)) {
                $e['name'] = 'invalid';
            }
        }
        $phone = $in['phone'] ?? null;
        if ($phone !== null && (!is_string($phone) || !preg_match('/^\+?[0-9]{10,15}$/', $phone))) {
            $e['phone'] = 'invalid';
        }
        if ($e !== []) {
            throw new ValidationException($e);
        }

        return new self((string) $email, is_string($name) ? $name : null, is_string($phone) ? $phone : null);
    }

    /** Lower-case, trimmed, syntactically valid, at most 254 chars; null otherwise. */
    public static function normalizeEmail(string $raw): ?string
    {
        $email = mb_strtolower(trim($raw));
        if ($email === '' || strlen($email) > 254 || preg_match('/[\x00-\x20<>"]/', $email)) {
            return null;
        }

        return filter_var($email, FILTER_VALIDATE_EMAIL) !== false ? $email : null;
    }

    /**
     * Several site accounts can share one e-mail. Pick deterministically: the
     * account whose login is that e-mail, else the most recently logged-in one,
     * else the oldest. Candidates must already exclude inactive and staff accounts.
     *
     * @param list<array{id:int, login:string, lastLogin:?int}> $candidates
     */
    public static function pick(string $email, array $candidates): ?int
    {
        if ($candidates === []) {
            return null;
        }
        foreach ($candidates as $c) {
            if (mb_strtolower($c['login']) === $email) {
                return $c['id'];
            }
        }
        usort($candidates, static fn (array $a, array $b): int => [($b['lastLogin'] ?? 0), $a['id']] <=> [($a['lastLogin'] ?? 0), $b['id']]);

        return $candidates[0]['id'];
    }
}
