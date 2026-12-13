<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Auth;

final class VerificationResult
{
    private function __construct(
        public readonly bool $valid,
        public readonly ?string $keyId,
        public readonly ?string $reason
    ) {
    }

    public static function ok(string $keyId): self
    {
        return new self(true, $keyId, null);
    }

    public static function fail(string $reason): self
    {
        return new self(false, null, $reason);
    }
}
