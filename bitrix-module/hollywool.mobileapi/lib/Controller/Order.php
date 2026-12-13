<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Controller;

use Bitrix\Main\Application;
use Bitrix\Main\Loader;
use Bitrix\Sale\Order as SaleOrder;
use Hollywool\MobileApi\Checkout\ModuleSettings;
use Hollywool\MobileApi\Checkout\OrderFactory;
use Hollywool\MobileApi\Checkout\ProblemList;
use Hollywool\MobileApi\Checkout\QuoteSerializer;
use Hollywool\MobileApi\Checkout\SitePolicyLocator;
use Hollywool\MobileApi\Domain\Checkout\CheckoutRequest;
use Hollywool\MobileApi\Domain\Checkout\ValidationException;
use Hollywool\MobileApi\Domain\Idempotency\Decision;
use Hollywool\MobileApi\Domain\Idempotency\IdempotencyPolicy;
use Hollywool\MobileApi\Idempotency\IdempotencyStore;

/**
 * hollywool:mobileapi.order.create  (header Idempotency-Key)
 * hollywool:mobileapi.order.list    {userId, beforeId?, limit?}
 * hollywool:mobileapi.order.get     {userId, orderId}
 */
final class Order extends ServiceController
{
    public function createAction(): ?array
    {
        $key = (string) $this->getRequest()->getHeader('Idempotency-Key');
        if (!IdempotencyPolicy::isValidKey($key)) {
            return $this->fail('HW_IDEMPOTENCY_KEY', 'Idempotency-Key header is required', 400);
        }
        $body = $this->jsonBody();
        try {
            $req = CheckoutRequest::fromArray(CheckoutRequest::STAGE_CREATE, $body);
        } catch (ValidationException $e) {
            return $this->fail('HW_VALIDATION', 'Invalid request', 400, ['fields' => $e->errors]);
        }
        $policy = SitePolicyLocator::find();
        if ($policy === null && !ModuleSettings::allowWithoutPolicy()) {
            // fail closed: without the site's rules an app order could bypass them
            return $this->fail('HW_POLICY_MISSING', 'Site checkout policy is not installed', 503);
        }

        $hash = IdempotencyPolicy::requestHash($body);
        $existing = IdempotencyStore::find($key);
        switch (IdempotencyPolicy::decide($existing, $hash, time())) {
            case Decision::Replay:
                return json_decode((string) $existing?->response, true) ?: ['orderId' => $existing?->orderId];
            case Decision::Mismatch:
                return $this->fail('HW_IDEMPOTENCY_MISMATCH', 'Idempotency-Key reused with a different body', 422);
            case Decision::InProgress:
                return $this->fail('HW_IN_PROGRESS', 'Same request is being processed', 409);
            case Decision::TakeOver:
                if ($existing === null || !IdempotencyStore::takeOver($existing)) {
                    return $this->fail('HW_IN_PROGRESS', 'Same request is being processed', 409);
                }
                break;
            case Decision::Proceed:
                if (!IdempotencyStore::tryInsertPending($key, $hash)) {
                    return $this->fail('HW_IN_PROGRESS', 'Same request is being processed', 409);
                }
                break;
        }

        try {
            $built = (new OrderFactory())->build($req, $policy);
            if (!$built->isSuccess()) {
                IdempotencyStore::release($key);

                return $this->fail('HW_UNAVAILABLE', 'Order cannot be placed', 409, ['problems' => ProblemList::fromErrors($built->getErrors())]);
            }
            /** @var SaleOrder $order */
            $order = $built->getData()['order'];
            if ($policy !== null) {
                $check = $policy->validate($order, $req);
                if (!$check->isSuccess()) {
                    IdempotencyStore::release($key);

                    return $this->fail('HW_RULES', 'Order violates shop rules', 422, ['problems' => ProblemList::fromErrors($check->getErrors())]);
                }
            }

            $conn = Application::getConnection();
            $conn->startTransaction();
            try {
                $saved = $order->save();
                if (!$saved->isSuccess()) {
                    $conn->rollbackTransaction();
                    IdempotencyStore::release($key);

                    return $this->fail('HW_SAVE_FAILED', 'Order was not saved', 409, ['problems' => ProblemList::fromErrors($saved->getErrors())]);
                }
                $response = $this->created($order, $built->getData()['shipment']);
                IdempotencyStore::markDone($key, (int) $order->getId(), json_encode($response, JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR));
                $conn->commitTransaction();
            } catch (\Throwable $e) {
                $conn->rollbackTransaction();
                throw $e;
            }

            return $response;
        } catch (\Throwable $e) {
            // pending record stays; it is taken over after the lease if nothing was saved
            Application::getInstance()->getExceptionHandler()->writeToLog($e);

            return $this->fail('HW_INTERNAL', 'Internal error', 500);
        }
    }

    public function listAction(): ?array
    {
        $b = $this->jsonBody();
        $userId = (int) ($b['userId'] ?? 0);
        $beforeId = (int) ($b['beforeId'] ?? 0);
        $limit = max(1, min(50, (int) ($b['limit'] ?? 20)));
        if ($userId <= 0 || !Loader::includeModule('sale')) {
            return $this->fail('HW_VALIDATION', 'userId is required', 400);
        }
        $filter = ['=USER_ID' => $userId];
        if ($beforeId > 0) {
            $filter['<ID'] = $beforeId;
        }
        $rows = SaleOrder::getList([
            'select' => ['ID', 'ACCOUNT_NUMBER', 'DATE_INSERT', 'STATUS_ID', 'CANCELED', 'PAYED', 'PRICE', 'CURRENCY'],
            'filter' => $filter,
            'order' => ['ID' => 'DESC'],
            'limit' => $limit + 1,
        ])->fetchAll();
        $more = count($rows) > $limit;
        $rows = array_slice($rows, 0, $limit);
        $items = array_map(static fn (array $r): array => [
            'id' => (int) $r['ID'],
            'number' => (string) $r['ACCOUNT_NUMBER'],
            'createdAt' => $r['DATE_INSERT'] instanceof \Bitrix\Main\Type\DateTime ? $r['DATE_INSERT']->format(\DateTimeInterface::ATOM) : null,
            'statusId' => (string) $r['STATUS_ID'],
            'canceled' => $r['CANCELED'] === 'Y',
            'paid' => $r['PAYED'] === 'Y',
            'total' => QuoteSerializer::money($r['PRICE']),
            'currency' => (string) $r['CURRENCY'],
        ], $rows);

        return ['items' => $items, 'nextBeforeId' => $more && $items !== [] ? $items[count($items) - 1]['id'] : null];
    }

    public function getAction(): ?array
    {
        $b = $this->jsonBody();
        $userId = (int) ($b['userId'] ?? 0);
        $orderId = (int) ($b['orderId'] ?? 0);
        if ($userId <= 0 || $orderId <= 0 || !Loader::includeModule('sale')) {
            return $this->fail('HW_VALIDATION', 'userId and orderId are required', 400);
        }
        $order = SaleOrder::load($orderId);
        if ($order === null || (int) $order->getUserId() !== $userId) {
            // same answer for "missing" and "someone else's"
            return $this->fail('HW_NOT_FOUND', 'Order not found', 404);
        }
        $shipment = null;
        foreach ($order->getShipmentCollection()->getNotSystemItems() as $s) {
            $shipment = $s;
            break;
        }
        $data = $shipment !== null ? QuoteSerializer::quote($order, $shipment, false) : [];
        $created = $order->getField('DATE_INSERT');

        return $data + [
            'id' => (int) $order->getId(),
            'number' => (string) $order->getField('ACCOUNT_NUMBER'),
            'statusId' => (string) $order->getField('STATUS_ID'),
            'createdAt' => $created instanceof \Bitrix\Main\Type\DateTime ? $created->format(\DateTimeInterface::ATOM) : null,
            'canceled' => $order->isCanceled(),
            'paid' => $order->isPaid(),
            'deliveryId' => $shipment ? (int) $shipment->getDeliveryId() : null,
            'trackingNumber' => $shipment ? ($shipment->getField('TRACKING_NUMBER') ?: null) : null,
            'payments' => $this->payments($order),
        ];
    }

    /** @return array<string, mixed> */
    private function created(SaleOrder $order, \Bitrix\Sale\Shipment $shipment): array
    {
        return QuoteSerializer::quote($order, $shipment, false) + [
            'orderId' => (int) $order->getId(),
            'number' => (string) $order->getField('ACCOUNT_NUMBER'),
            'payments' => $this->payments($order),
        ];
    }

    /** @return list<array<string, mixed>> */
    private function payments(SaleOrder $order): array
    {
        $out = [];
        foreach ($order->getPaymentCollection() as $p) {
            if ($p->isInner()) {
                continue;
            }
            $out[] = [
                'id' => (int) $p->getId(),
                'paySystemId' => (int) $p->getPaymentSystemId(),
                'sum' => QuoteSerializer::money($p->getSum()),
                'paid' => $p->isPaid(),
                // relative path; the BFF prefixes the site host it is configured with
                'payPath' => $p->isPaid() ? null : ModuleSettings::paymentPath() . '?' . http_build_query([
                    'ORDER_ID' => $order->getField('ACCOUNT_NUMBER'),
                    'PAYMENT_ID' => $p->getField('ACCOUNT_NUMBER'),
                    'HASH' => $order->getHash(),
                ]),
            ];
        }

        return $out;
    }
}
