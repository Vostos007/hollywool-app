<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests\Domain;

use Hollywool\MobileApi\Domain\Auth\RequestSignature;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

final class RequestSignatureTest extends TestCase
{
    private const SECRET = 'test-secret-test-secret-test-secret-0001';
    private const NOW = 1_800_000_000;
    private const PATH = '/bitrix/services/main/ajax.php?action=hollywool:mobileapi.changes.list';

    private RequestSignature $sig;

    protected function setUp(): void
    {
        $this->sig = new RequestSignature(['k1' => self::SECRET, 'k2' => str_repeat('x', 32)]);
    }

    public function testValidSignaturePasses(): void
    {
        $s = $this->sig->sign('k1', 'post', self::PATH, self::NOW, '{"since":"0"}');
        $r = $this->sig->verify('k1', (string) self::NOW, $s, 'POST', self::PATH, '{"since":"0"}', self::NOW + 10);
        self::assertTrue($r->valid);
        self::assertSame('k1', $r->keyId);
    }

    public function testMatchesReferenceVectorUsedByTheBff(): void
    {
        // same vector is asserted by the BFF client tests, keeps both sides in sync
        $canonical = RequestSignature::canonical('POST', '/x', 1700000000, 'k1', '{}');
        self::assertSame("POST\n/x\n1700000000\nk1\n" . hash('sha256', '{}'), $canonical);
        self::assertSame(hash_hmac('sha256', $canonical, self::SECRET), $this->sig->sign('k1', 'POST', '/x', 1700000000, '{}'));
    }

    /**
     * @return iterable<string, array{0:string,1:string,2:string,3:string,4:string}>
     */
    public static function tampered(): iterable
    {
        yield 'body changed' => ['k1', (string) self::NOW, 'POST', self::PATH, '{"since":"1"}'];
        yield 'path changed' => ['k1', (string) self::NOW, 'POST', self::PATH . '&x=1', '{"since":"0"}'];
        yield 'method changed' => ['k1', (string) self::NOW, 'GET', self::PATH, '{"since":"0"}'];
        yield 'other key id' => ['k2', (string) self::NOW, 'POST', self::PATH, '{"since":"0"}'];
        yield 'timestamp changed' => ['k1', (string) (self::NOW + 1), 'POST', self::PATH, '{"since":"0"}'];
    }

    #[DataProvider('tampered')]
    public function testTamperingFails(string $keyId, string $ts, string $method, string $path, string $body): void
    {
        $good = $this->sig->sign('k1', 'POST', self::PATH, self::NOW, '{"since":"0"}');
        $r = $this->sig->verify($keyId, $ts, $good, $method, $path, $body, self::NOW);
        self::assertFalse($r->valid);
    }

    public function testStaleTimestampFails(): void
    {
        $s = $this->sig->sign('k1', 'POST', self::PATH, self::NOW, '');
        self::assertSame('stale_timestamp', $this->sig->verify('k1', (string) self::NOW, $s, 'POST', self::PATH, '', self::NOW + 301)->reason);
        self::assertTrue($this->sig->verify('k1', (string) self::NOW, $s, 'POST', self::PATH, '', self::NOW - 300)->valid);
    }

    public function testMissingOrMalformedHeaders(): void
    {
        self::assertSame('missing_headers', $this->sig->verify(null, '1', 'a', 'POST', '/', '', self::NOW)->reason);
        self::assertSame('unknown_key', $this->sig->verify('nope', (string) self::NOW, str_repeat('a', 64), 'POST', '/', '', self::NOW)->reason);
        self::assertSame('bad_timestamp', $this->sig->verify('k1', '12abc', str_repeat('a', 64), 'POST', '/', '', self::NOW)->reason);
        self::assertSame('bad_signature_format', $this->sig->verify('k1', (string) self::NOW, 'XYZ', 'POST', '/', '', self::NOW)->reason);
    }

    public function testShortSecretRejected(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        new RequestSignature(['k1' => 'short']);
    }

    public function testBadKeyIdRejected(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        new RequestSignature(['bad id' => str_repeat('x', 32)]);
    }
}
