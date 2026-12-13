<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests\Domain;

use Hollywool\MobileApi\Domain\Checkout\CheckoutRequest;
use Hollywool\MobileApi\Domain\Checkout\ValidationException;
use PHPUnit\Framework\TestCase;

final class CheckoutRequestTest extends TestCase
{
    /** @return array<string, mixed> */
    private static function quote(): array
    {
        return [
            'userId' => 15,
            'lines' => [['productId' => 101, 'quantity' => 3], ['productId' => '102', 'quantity' => 1]],
            'coupon' => 'ВЯЗАНИЕ-10',
            'bonusToSpend' => 200,
            'locationCode' => '0000073738',
        ];
    }

    /** @return array<string, mixed> */
    private static function create(): array
    {
        return self::quote() + [
            'deliveryId' => 12,
            'paySystemId' => 4,
            'recipient' => ['name' => 'Анна Петрова', 'phone' => '+79990001122', 'email' => 'anna@example.com'],
            'address' => ['line' => 'ул. Примерная, 1', 'apartment' => '5', 'postalCode' => '190000'],
            'comment' => "Позвонить заранее\nспасибо",
        ];
    }

    /**
     * @param array<string, mixed> $in
     * @return array<string, string>
     */
    private static function errors(string $stage, array $in): array
    {
        try {
            CheckoutRequest::fromArray($stage, $in);
        } catch (ValidationException $e) {
            return $e->errors;
        }

        return [];
    }

    public function testValidQuote(): void
    {
        $r = CheckoutRequest::fromArray(CheckoutRequest::STAGE_QUOTE, self::quote());
        self::assertSame(15, $r->userId);
        self::assertCount(2, $r->lines);
        self::assertSame(102, $r->lines[1]->productId);
        self::assertSame('ВЯЗАНИЕ-10', $r->coupon);
        self::assertNull($r->deliveryId);
    }

    public function testValidCreate(): void
    {
        $r = CheckoutRequest::fromArray(CheckoutRequest::STAGE_CREATE, self::create());
        self::assertSame(12, $r->deliveryId);
        self::assertSame('+79990001122', $r->recipient['phone'] ?? null);
        self::assertSame('5', $r->address['apartment'] ?? null);
    }

    public function testCreateNeedsDeliveryPaymentRecipient(): void
    {
        $e = self::errors(CheckoutRequest::STAGE_CREATE, self::quote());
        self::assertSame(['deliveryId', 'paySystemId', 'recipient'], array_keys($e));
    }

    public function testLinesAreChecked(): void
    {
        $in = self::quote();
        $in['lines'] = [['productId' => 0, 'quantity' => 1], ['productId' => 5, 'quantity' => 1000], ['productId' => 6, 'quantity' => 1], ['productId' => 6, 'quantity' => 2], ['productId' => '1e3', 'quantity' => 1]];
        $e = self::errors(CheckoutRequest::STAGE_QUOTE, $in);
        self::assertSame('required_positive_int', $e['lines[0].productId']);
        self::assertSame('out_of_range', $e['lines[1].quantity']);
        self::assertSame('duplicate', $e['lines[3].productId']);
        self::assertSame('required_positive_int', $e['lines[4].productId']);
    }

    public function testEmptyOrMapLinesRejected(): void
    {
        $in = self::quote();
        $in['lines'] = [];
        self::assertArrayHasKey('lines', self::errors(CheckoutRequest::STAGE_QUOTE, $in));
        $in['lines'] = ['a' => ['productId' => 1, 'quantity' => 1]];
        self::assertArrayHasKey('lines', self::errors(CheckoutRequest::STAGE_QUOTE, $in));
    }

    public function testBonusMustBeNonNegativeInt(): void
    {
        foreach ([-1, 1.5, '100'] as $bad) {
            $in = self::quote();
            $in['bonusToSpend'] = $bad;
            self::assertArrayHasKey('bonusToSpend', self::errors(CheckoutRequest::STAGE_QUOTE, $in));
        }
    }

    public function testInjectionLikeInputsRejected(): void
    {
        $in = self::create();
        $in['coupon'] = "X' OR 1=1 --";
        $in['locationCode'] = '../../etc';
        $in['recipient'] = ['name' => '<script>', 'phone' => '12', 'email' => 'not-an-email'];
        $e = self::errors(CheckoutRequest::STAGE_CREATE, $in);
        foreach (['coupon', 'locationCode', 'recipient.name', 'recipient.phone', 'recipient.email'] as $k) {
            self::assertArrayHasKey($k, $e);
        }
    }

    public function testUserIdRequired(): void
    {
        $in = self::quote();
        unset($in['userId']);
        self::assertArrayHasKey('userId', self::errors(CheckoutRequest::STAGE_QUOTE, $in));
    }

    public function testEmptyStringsAreAbsent(): void
    {
        $in = self::quote();
        $in['coupon'] = '   ';
        self::assertNull(CheckoutRequest::fromArray(CheckoutRequest::STAGE_QUOTE, $in)->coupon);
    }
}
