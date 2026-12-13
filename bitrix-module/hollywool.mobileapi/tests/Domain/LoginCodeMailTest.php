<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests\Domain;

use Hollywool\MobileApi\Domain\Checkout\ValidationException;
use Hollywool\MobileApi\Domain\User\LoginCodeMail;
use PHPUnit\Framework\TestCase;

final class LoginCodeMailTest extends TestCase
{
    public function testValid(): void
    {
        $m = LoginCodeMail::fromArray(['email' => 'A@Example.com', 'code' => '048213', 'ttlMinutes' => 10]);
        self::assertSame(['EMAIL_TO' => 'a@example.com', 'CODE' => '048213', 'TTL_MINUTES' => '10'], $m->fields());
    }

    public function testInvalid(): void
    {
        try {
            LoginCodeMail::fromArray(['email' => "a@example.com\nBcc: b@example.com", 'code' => '12a4', 'ttlMinutes' => 60]);
            self::fail('expected validation error');
        } catch (ValidationException $e) {
            self::assertSame(['email', 'code', 'ttlMinutes'], array_keys($e->errors));
        }
    }

    public function testCodeMustBeString(): void
    {
        $this->expectException(ValidationException::class);
        LoginCodeMail::fromArray(['email' => 'a@example.com', 'code' => 123456, 'ttlMinutes' => 5]);
    }
}
