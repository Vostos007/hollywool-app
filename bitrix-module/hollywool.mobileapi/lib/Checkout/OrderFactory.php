<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Checkout;

use Bitrix\Currency\CurrencyManager;
use Bitrix\Main\Error;
use Bitrix\Main\Loader;
use Bitrix\Main\Result;
use Bitrix\Sale\Basket;
use Bitrix\Sale\Delivery\Services\EmptyDeliveryService;
use Bitrix\Sale\Delivery\Services\Manager as DeliveryManager;
use Bitrix\Sale\DiscountCouponsManager;
use Bitrix\Sale\Order;
use Bitrix\Sale\PaySystem\Manager as PaySystemManager;
use Hollywool\MobileApi\Domain\Checkout\CheckoutRequest;

/**
 * Builds an unsaved Bitrix order ("virtual order") from a checkout request with
 * the shop's own engine: catalog prices, discounts, coupons, delivery and payment
 * restrictions are computed by Bitrix exactly as for the website.
 */
final class OrderFactory
{
    public function build(CheckoutRequest $req, ?SitePolicyInterface $policy): Result
    {
        $result = new Result();
        foreach (['sale', 'catalog', 'currency'] as $m) {
            if (!Loader::includeModule($m)) {
                return $result->addError(new Error('Module ' . $m . ' is not installed', 'HW_MODULE_MISSING'));
            }
        }
        $siteId = ModuleSettings::siteId();
        $currency = CurrencyManager::getBaseCurrency();

        DiscountCouponsManager::init(DiscountCouponsManager::MODE_CLIENT, ['userId' => $req->userId], true);
        DiscountCouponsManager::clear(true);
        if ($req->coupon !== null) {
            DiscountCouponsManager::add($req->coupon);
        }

        $order = Order::create($siteId, $req->userId, $currency);
        $order->setPersonTypeId(ModuleSettings::personTypeId());

        $basket = Basket::create($siteId);
        foreach ($req->lines as $line) {
            $item = $basket->createItem('catalog', $line->productId);
            $set = $item->setFields([
                'QUANTITY' => $line->quantity,
                'CURRENCY' => $currency,
                'LID' => $siteId,
                'PRODUCT_PROVIDER_CLASS' => \Bitrix\Catalog\Product\Basket::getDefaultProviderName(),
            ]);
            if (!$set->isSuccess()) {
                $result->addError(new Error('Line is not available', 'HW_LINE_UNAVAILABLE', ['productId' => $line->productId]));
            }
        }
        if (!$result->isSuccess()) {
            return $result;
        }
        $refresh = $basket->refresh();
        if (!$refresh->isSuccess()) {
            $result->addErrors($refresh->getErrors());
        }
        foreach ($req->lines as $line) {
            $item = $basket->getExistsItem('catalog', $line->productId);
            if ($item === null || !$item->canBuy() || (float) $item->getQuantity() < $line->quantity) {
                $result->addError(new Error('Line is not available in the requested quantity', 'HW_LINE_UNAVAILABLE', [
                    'productId' => $line->productId,
                    'available' => $item ? (float) $item->getQuantity() : 0,
                ]));
            }
        }
        if (!$result->isSuccess()) {
            return $result;
        }
        $order->setBasket($basket);

        $props = $order->getPropertyCollection();
        $props->getDeliveryLocation()?->setValue($req->locationCode);
        if ($req->postalCode !== null) {
            $props->getDeliveryLocationZip()?->setValue($req->postalCode);
        }
        if ($req->recipient !== null) {
            $props->getPayerName()?->setValue($req->recipient['name']);
            $props->getPhone()?->setValue($req->recipient['phone']);
            if ($req->recipient['email'] !== null) {
                $props->getUserEmail()?->setValue($req->recipient['email']);
            }
        }
        if ($req->address !== null) {
            $line = trim(implode(', ', array_filter([$req->address['line'], $req->address['apartment'] !== null ? 'кв. ' . $req->address['apartment'] : null])));
            if ($line !== '') {
                $props->getAddress()?->setValue($line);
            }
        }
        if ($req->comment !== null) {
            $order->setField('USER_DESCRIPTION', $req->comment);
        }

        $shipment = $order->getShipmentCollection()->createItem(
            $req->deliveryId !== null
                ? DeliveryManager::getObjectById($req->deliveryId)
                : DeliveryManager::getObjectById(EmptyDeliveryService::getEmptyDeliveryServiceId())
        );
        foreach ($basket as $basketItem) {
            $shipment->getShipmentItemCollection()->createItem($basketItem)?->setQuantity($basketItem->getQuantity());
        }
        if ($req->deliveryId !== null && !$this->deliveryAllowed($shipment, $req->deliveryId)) {
            return $result->addError(new Error('Delivery is not available for this order', 'HW_DELIVERY_UNAVAILABLE'));
        }

        if ($policy !== null) {
            $prep = $policy->prepare($order, $req);
            if (!$prep->isSuccess()) {
                return $result->addErrors($prep->getErrors());
            }
        }

        $final = $order->doFinalAction(true);
        if (!$final->isSuccess()) {
            $result->addErrors($final->getErrors());
        }

        if ($req->paySystemId !== null) {
            $payment = $order->getPaymentCollection()->createItem(PaySystemManager::getObjectById($req->paySystemId));
            $payment->setField('SUM', $order->getPrice() - $order->getPaymentCollection()->getPaidSum() - $this->innerPaid($order, $payment));
            $payment->setField('CURRENCY', $currency);
            $allowed = array_map('intval', array_keys(PaySystemManager::getListWithRestrictions($payment)));
            if (!in_array($req->paySystemId, $allowed, true)) {
                return $result->addError(new Error('Payment method is not available for this order', 'HW_PAYMENT_UNAVAILABLE'));
            }
        }

        return $result->setData(['order' => $order, 'shipment' => $shipment]);
    }

    private function deliveryAllowed(\Bitrix\Sale\Shipment $shipment, int $deliveryId): bool
    {
        return array_key_exists($deliveryId, DeliveryManager::getRestrictedObjectsList($shipment));
    }

    /** Sum already covered by other payments in the order (e.g. bonus points added by the site policy). */
    private function innerPaid(Order $order, \Bitrix\Sale\Payment $exclude): float
    {
        $sum = 0.0;
        foreach ($order->getPaymentCollection() as $p) {
            if ($p !== $exclude && !$p->isPaid()) {
                $sum += (float) $p->getSum();
            }
        }

        return $sum;
    }
}
