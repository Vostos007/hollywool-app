<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Controller;

use Hollywool\MobileApi\Checkout\ModuleSettings;
use Hollywool\MobileApi\Checkout\OrderFactory;
use Hollywool\MobileApi\Checkout\ProblemList;
use Hollywool\MobileApi\Checkout\QuoteSerializer;
use Hollywool\MobileApi\Checkout\SitePolicyLocator;
use Hollywool\MobileApi\Domain\Checkout\CheckoutRequest;
use Hollywool\MobileApi\Domain\Checkout\ValidationException;

/**
 * hollywool:mobileapi.checkout.quote — the "virtual order": totals, discounts,
 * bonus limits, delivery and payment options computed by the site's engine and
 * the site's own rules. Nothing is saved.
 */
final class Checkout extends ServiceController
{
    public function quoteAction(): ?array
    {
        try {
            $req = CheckoutRequest::fromArray(CheckoutRequest::STAGE_QUOTE, $this->jsonBody());
        } catch (ValidationException $e) {
            return $this->fail('HW_VALIDATION', 'Invalid request', 400, ['fields' => $e->errors]);
        }
        $policy = SitePolicyLocator::find();
        if ($policy === null && !ModuleSettings::allowWithoutPolicy()) {
            return $this->fail('HW_POLICY_MISSING', 'Site checkout policy is not installed', 503);
        }

        $built = (new OrderFactory())->build($req, $policy);
        if (!$built->isSuccess()) {
            return $this->fail('HW_UNAVAILABLE', 'Order cannot be calculated', 409, ['problems' => ProblemList::fromErrors($built->getErrors())]);
        }
        /** @var \Bitrix\Sale\Order $order */
        $order = $built->getData()['order'];
        $data = QuoteSerializer::quote($order, $built->getData()['shipment'], true);
        $data['problems'] = [];
        if ($policy !== null) {
            $check = $policy->validate($order, $req);
            $data['problems'] = ProblemList::fromErrors($check->getErrors());
            $data['site'] = $policy->describe($order, $req);
        }

        return $data;
    }
}
