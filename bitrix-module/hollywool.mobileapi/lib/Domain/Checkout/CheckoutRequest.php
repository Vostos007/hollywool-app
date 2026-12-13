<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Checkout;

/**
 * Normalized checkout input, shared by "quote" (virtual order) and "create".
 * Built only through fromArray(), which validates everything coming from the BFF.
 */
final class CheckoutRequest
{
    public const STAGE_QUOTE = 'quote';
    public const STAGE_CREATE = 'create';

    public const MAX_LINES = 200;
    public const MAX_QUANTITY = 999;

    /**
     * @param list<CheckoutLine> $lines
     * @param list<int> $giftProductIds
     * @param array{name:string, phone:string, email:?string}|null $recipient
     * @param array{line:?string, apartment:?string, postalCode:?string}|null $address
     */
    private function __construct(
        public readonly string $stage,
        public readonly int $userId,
        public readonly array $lines,
        public readonly ?string $coupon,
        public readonly int $bonusToSpend,
        public readonly string $locationCode,
        public readonly ?string $postalCode,
        public readonly ?int $deliveryId,
        public readonly ?int $paySystemId,
        public readonly ?string $pickupPointId,
        public readonly ?array $recipient,
        public readonly ?array $address,
        public readonly ?string $comment,
        public readonly array $giftProductIds
    ) {
    }

    /**
     * @param array<string, mixed> $in
     */
    public static function fromArray(string $stage, array $in): self
    {
        if ($stage !== self::STAGE_QUOTE && $stage !== self::STAGE_CREATE) {
            throw new \InvalidArgumentException('Unknown stage');
        }
        $e = [];

        $userId = self::positiveInt($in['userId'] ?? null);
        if ($userId === null) {
            $e['userId'] = 'required_positive_int';
        }

        $lines = [];
        $rawLines = $in['lines'] ?? null;
        if (!is_array($rawLines) || $rawLines === [] || !array_is_list($rawLines)) {
            $e['lines'] = 'required_non_empty_list';
        } elseif (count($rawLines) > self::MAX_LINES) {
            $e['lines'] = 'too_many';
        } else {
            $seen = [];
            foreach ($rawLines as $i => $line) {
                $pid = is_array($line) ? self::positiveInt($line['productId'] ?? null) : null;
                $qty = is_array($line) ? self::positiveInt($line['quantity'] ?? null) : null;
                if ($pid === null) {
                    $e["lines[$i].productId"] = 'required_positive_int';
                    continue;
                }
                if ($qty === null || $qty > self::MAX_QUANTITY) {
                    $e["lines[$i].quantity"] = 'out_of_range';
                    continue;
                }
                if (isset($seen[$pid])) {
                    $e["lines[$i].productId"] = 'duplicate';
                    continue;
                }
                $seen[$pid] = true;
                $lines[] = new CheckoutLine($pid, $qty);
            }
        }

        $coupon = self::optString($in['coupon'] ?? null, 64, '/^[\p{L}\p{N}_\-]+$/u');
        if ($coupon === false) {
            $e['coupon'] = 'invalid';
        }

        $bonus = $in['bonusToSpend'] ?? 0;
        if (!is_int($bonus) || $bonus < 0 || $bonus > 10_000_000) {
            $e['bonusToSpend'] = 'out_of_range';
            $bonus = 0;
        }

        $location = self::optString($in['locationCode'] ?? null, 32, '/^[0-9A-Za-z_]+$/');
        if (!is_string($location)) {
            $e['locationCode'] = 'required';
        }
        $postal = self::optString($in['postalCode'] ?? null, 12, '/^[0-9A-Za-z \-]+$/');
        if ($postal === false) {
            $e['postalCode'] = 'invalid';
        }

        $deliveryId = array_key_exists('deliveryId', $in) && $in['deliveryId'] !== null ? self::positiveInt($in['deliveryId']) : null;
        if (array_key_exists('deliveryId', $in) && $in['deliveryId'] !== null && $deliveryId === null) {
            $e['deliveryId'] = 'invalid';
        }
        $paySystemId = array_key_exists('paySystemId', $in) && $in['paySystemId'] !== null ? self::positiveInt($in['paySystemId']) : null;
        if (array_key_exists('paySystemId', $in) && $in['paySystemId'] !== null && $paySystemId === null) {
            $e['paySystemId'] = 'invalid';
        }
        $pickup = self::optString($in['pickupPointId'] ?? null, 64, '/^[0-9A-Za-z_\-:.]+$/');
        if ($pickup === false) {
            $e['pickupPointId'] = 'invalid';
        }

        $recipient = null;
        if (isset($in['recipient'])) {
            $r = $in['recipient'];
            $name = is_array($r) ? self::optString($r['name'] ?? null, 200, '/^[^\x00-\x1F<>]+$/u') : false;
            $phone = is_array($r) ? self::optString($r['phone'] ?? null, 20, '/^\+?[0-9]{10,15}$/') : false;
            $email = is_array($r) ? self::optString($r['email'] ?? null, 254, null) : false;
            if (is_string($email) && filter_var($email, FILTER_VALIDATE_EMAIL) === false) {
                $email = false;
            }
            if (!is_string($name)) {
                $e['recipient.name'] = 'required';
            }
            if (!is_string($phone)) {
                $e['recipient.phone'] = 'required_e164';
            }
            if ($email === false) {
                $e['recipient.email'] = 'invalid';
            }
            if (is_string($name) && is_string($phone) && $email !== false) {
                $recipient = ['name' => $name, 'phone' => $phone, 'email' => $email];
            }
        }

        $address = null;
        if (isset($in['address'])) {
            $a = $in['address'];
            $line = is_array($a) ? self::optString($a['line'] ?? null, 500, '/^[^\x00-\x1F<>]+$/u') : false;
            $apt = is_array($a) ? self::optString($a['apartment'] ?? null, 32, '/^[^\x00-\x1F<>]+$/u') : false;
            $apc = is_array($a) ? self::optString($a['postalCode'] ?? null, 12, '/^[0-9A-Za-z \-]+$/') : false;
            if ($line === false || $apt === false || $apc === false) {
                $e['address'] = 'invalid';
            } else {
                $address = ['line' => $line, 'apartment' => $apt, 'postalCode' => $apc];
            }
        }

        $comment = self::optString($in['comment'] ?? null, 1000, '/^[^\x00-\x08\x0B\x0C\x0E-\x1F]*$/u');
        if ($comment === false) {
            $e['comment'] = 'invalid';
        }

        $gifts = [];
        foreach ((array) ($in['giftProductIds'] ?? []) as $i => $g) {
            $gid = self::positiveInt($g);
            if ($gid === null) {
                $e["giftProductIds[$i]"] = 'invalid';
            } else {
                $gifts[] = $gid;
            }
        }

        if ($stage === self::STAGE_CREATE) {
            if ($deliveryId === null && !isset($e['deliveryId'])) {
                $e['deliveryId'] = 'required';
            }
            if ($paySystemId === null && !isset($e['paySystemId'])) {
                $e['paySystemId'] = 'required';
            }
            if ($recipient === null && !isset($e['recipient.name']) && !isset($e['recipient.phone'])) {
                $e['recipient'] = 'required';
            }
        }

        if ($e !== []) {
            throw new ValidationException($e);
        }

        return new self(
            $stage,
            (int) $userId,
            $lines,
            is_string($coupon) ? $coupon : null,
            $bonus,
            (string) $location,
            is_string($postal) ? $postal : null,
            $deliveryId,
            $paySystemId,
            is_string($pickup) ? $pickup : null,
            $recipient,
            $address,
            is_string($comment) ? $comment : null,
            array_values(array_unique($gifts))
        );
    }

    private static function positiveInt(mixed $v): ?int
    {
        if (is_int($v)) {
            return $v > 0 ? $v : null;
        }
        if (is_string($v) && preg_match('/^[1-9][0-9]{0,9}$/', $v)) {
            return (int) $v;
        }

        return null;
    }

    /**
     * @return string|null|false null when absent/empty, false when invalid
     */
    private static function optString(mixed $v, int $maxLen, ?string $pattern): string|null|false
    {
        if ($v === null) {
            return null;
        }
        if (!is_string($v)) {
            return false;
        }
        $v = trim($v);
        if ($v === '') {
            return null;
        }
        if (mb_strlen($v) > $maxLen) {
            return false;
        }
        if ($pattern !== null && !preg_match($pattern, $v)) {
            return false;
        }

        return $v;
    }
}
