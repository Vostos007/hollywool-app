<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Auth;

/**
 * HMAC-SHA256 signature of a service-to-service request (BFF -> Bitrix).
 *
 * Canonical string: METHOD \n PATH?QUERY \n TIMESTAMP \n KEY_ID \n sha256(body)
 * Several keys may be active at once, so a key can be rotated without downtime.
 * Pure PHP, no Bitrix dependencies: unit-tested in public CI.
 */
final class RequestSignature
{
    public const MAX_CLOCK_SKEW_SECONDS = 300;
    private const MIN_SECRET_BYTES = 32;

    /** @var array<string, string> keyId => secret */
    private array $keys;

    /**
     * @param array<array-key, string> $keys
     */
    public function __construct(array $keys)
    {
        foreach ($keys as $id => $secret) {
            $id = (string) $id;
            if (!preg_match('/^[A-Za-z0-9_-]{1,32}$/', $id)) {
                throw new \InvalidArgumentException('Invalid key id');
            }
            if (strlen($secret) < self::MIN_SECRET_BYTES) {
                throw new \InvalidArgumentException('Secret for key ' . $id . ' is too short');
            }
        }
        $this->keys = [];
        foreach ($keys as $id => $secret) {
            $this->keys[(string) $id] = $secret;
        }
    }

    public static function canonical(string $method, string $pathWithQuery, int $timestamp, string $keyId, string $body): string
    {
        return strtoupper($method) . "\n" . $pathWithQuery . "\n" . $timestamp . "\n" . $keyId . "\n" . hash('sha256', $body);
    }

    public function sign(string $keyId, string $method, string $pathWithQuery, int $timestamp, string $body): string
    {
        if (!isset($this->keys[$keyId])) {
            throw new \InvalidArgumentException('Unknown key id');
        }

        return hash_hmac('sha256', self::canonical($method, $pathWithQuery, $timestamp, $keyId, $body), $this->keys[$keyId]);
    }

    /**
     * @return VerificationResult never throws on bad input, the caller turns failures into 401
     */
    public function verify(
        ?string $keyId,
        ?string $timestampHeader,
        ?string $signature,
        string $method,
        string $pathWithQuery,
        string $body,
        int $now
    ): VerificationResult {
        if ($keyId === null || $timestampHeader === null || $signature === null) {
            return VerificationResult::fail('missing_headers');
        }
        if (!isset($this->keys[$keyId])) {
            return VerificationResult::fail('unknown_key');
        }
        if (!preg_match('/^\d{1,12}$/', $timestampHeader)) {
            return VerificationResult::fail('bad_timestamp');
        }
        $timestamp = (int) $timestampHeader;
        if (abs($now - $timestamp) > self::MAX_CLOCK_SKEW_SECONDS) {
            return VerificationResult::fail('stale_timestamp');
        }
        if (!preg_match('/^[0-9a-f]{64}$/', $signature)) {
            return VerificationResult::fail('bad_signature_format');
        }
        $expected = $this->sign($keyId, $method, $pathWithQuery, $timestamp, $body);
        if (!hash_equals($expected, $signature)) {
            return VerificationResult::fail('signature_mismatch');
        }

        return VerificationResult::ok($keyId);
    }
}
