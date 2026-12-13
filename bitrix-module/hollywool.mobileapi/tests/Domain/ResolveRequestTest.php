<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests\Domain;

use Hollywool\MobileApi\Domain\Checkout\ValidationException;
use Hollywool\MobileApi\Domain\User\ResolveRequest;
use PHPUnit\Framework\TestCase;

final class ResolveRequestTest extends TestCase
{
    public function testNormalizesEmail(): void
    {
        $r = ResolveRequest::fromArray(['email' => '  Anna.Petrova@Example.COM ', 'name' => ' Анна ']);
        self::assertSame('anna.petrova@example.com', $r->email);
        self::assertSame('Анна', $r->name);
        self::assertNull($r->phone);
    }

    public function testRejectsBadInput(): void
    {
        try {
            ResolveRequest::fromArray(['email' => 'a@b', 'name' => '<script>', 'phone' => '123']);
            self::fail('expected validation error');
        } catch (ValidationException $e) {
            self::assertSame(['email', 'name', 'phone'], array_keys($e->errors));
        }
        self::assertNull(ResolveRequest::normalizeEmail("x@example.com\r\nBcc: y@example.com"));
        self::assertNull(ResolveRequest::normalizeEmail('two words@example.com'));
    }

    public function testPickPrefersLoginEqualToEmail(): void
    {
        $id = ResolveRequest::pick('a@example.com', [
            ['id' => 5, 'login' => 'anna', 'lastLogin' => 2000],
            ['id' => 9, 'login' => 'A@example.com', 'lastLogin' => 10],
        ]);
        self::assertSame(9, $id);
    }

    public function testPickThenMostRecentLoginThenOldest(): void
    {
        self::assertSame(5, ResolveRequest::pick('a@example.com', [
            ['id' => 3, 'login' => 'x', 'lastLogin' => 100],
            ['id' => 5, 'login' => 'y', 'lastLogin' => 200],
        ]));
        self::assertSame(3, ResolveRequest::pick('a@example.com', [
            ['id' => 7, 'login' => 'x', 'lastLogin' => null],
            ['id' => 3, 'login' => 'y', 'lastLogin' => null],
        ]));
        self::assertNull(ResolveRequest::pick('a@example.com', []));
    }
}
