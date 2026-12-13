<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Checkout;

use Bitrix\Sale\Delivery\Services\Manager as DeliveryManager;
use Bitrix\Sale\DiscountCouponsManager;
use Bitrix\Sale\Order;
use Bitrix\Sale\PaySystem\Manager as PaySystemManager;
use Bitrix\Sale\Shipment;

/**
 * Turns a calculated virtual order into plain data for the BFF. Money as
 * decimal strings, never floats in JSON.
 */
final class QuoteSerializer
{
    /** @return array<string, mixed> */
    public static function quote(Order $order, Shipment $shipment, bool $withOptions): array
    {
        $lines = [];
        foreach ($order->getBasket() as $item) {
            $lines[] = [
                'productId' => (int) $item->getProductId(),
                'name' => (string) $item->getField('NAME'),
                'quantity' => (float) $item->getQuantity(),
                'basePrice' => self::money($item->getBasePrice()),
                'price' => self::money($item->getPrice()),
                'total' => self::money($item->getFinalPrice()),
                'discountName' => $item->getField('DISCOUNT_NAME') ?: null,
            ];
        }
        $basket = $order->getBasket();
        $data = [
            'currency' => $order->getCurrency(),
            'lines' => $lines,
            'itemsBaseTotal' => self::money($basket->getBasePrice()),
            'itemsTotal' => self::money($basket->getPrice()),
            'discountTotal' => self::money($basket->getBasePrice() - $basket->getPrice()),
            'deliveryPrice' => self::money($order->getDeliveryPrice()),
            'total' => self::money($order->getPrice()),
            'coupons' => self::coupons(),
        ];
        if ($withOptions) {
            $data['deliveryOptions'] = self::deliveries($shipment);
            $data['paymentOptions'] = self::paySystems($order);
        }

        return $data;
    }

    /** @return list<array<string, mixed>> */
    private static function deliveries(Shipment $shipment): array
    {
        $out = [];
        foreach (DeliveryManager::getRestrictedObjectsList($shipment) as $id => $service) {
            if ($service instanceof \Bitrix\Sale\Delivery\Services\EmptyDeliveryService) {
                continue;
            }
            $row = ['id' => (int) $id, 'name' => (string) $service->getNameWithParent(), 'code' => (string) $service->getCode(), 'price' => null, 'period' => null, 'error' => null];
            try {
                $calc = $service->calculate($shipment);
                if ($calc->isSuccess()) {
                    $row['price'] = self::money($calc->getPrice());
                    $row['period'] = $calc->getPeriodDescription() ?: null;
                } else {
                    $row['error'] = 'calculation_failed';
                }
            } catch (\Throwable) {
                $row['error'] = 'calculation_failed';
            }
            $out[] = $row;
        }

        return $out;
    }

    /** @return list<array<string, mixed>> */
    private static function paySystems(Order $order): array
    {
        $payment = $order->getPaymentCollection()->createItem();
        $payment->setField('SUM', $order->getPrice());
        $out = [];
        foreach (PaySystemManager::getListWithRestrictions($payment) as $id => $ps) {
            if ((int) $id === (int) PaySystemManager::getInnerPaySystemId()) {
                continue;
            }
            $out[] = ['id' => (int) $id, 'name' => (string) ($ps['NAME'] ?? ''), 'actionFile' => (string) ($ps['ACTION_FILE'] ?? '')];
        }
        $payment->delete();

        return $out;
    }

    /** @return list<array{coupon:string, applied:bool}> */
    private static function coupons(): array
    {
        $out = [];
        foreach (DiscountCouponsManager::get(true, [], true, true) as $c) {
            $out[] = ['coupon' => (string) $c['COUPON'], 'applied' => ($c['STATUS'] ?? null) === DiscountCouponsManager::STATUS_APPLYED];
        }

        return $out;
    }

    public static function money(float|int|string|null $v): string
    {
        return number_format(round((float) $v, 2), 2, '.', '');
    }
}
