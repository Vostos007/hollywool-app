<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Security;

use Bitrix\Main\Context;
use Bitrix\Main\Engine\ActionFilter\Base;
use Bitrix\Main\Error;
use Bitrix\Main\Event;
use Bitrix\Main\EventResult;

/**
 * Only the BFF may call the module. Every request is HMAC-signed
 * (headers X-Hw-Key-Id, X-Hw-Timestamp, X-Hw-Signature), optionally also
 * limited by source IP. No configured keys = everything is refused.
 */
final class ServiceAuthFilter extends Base
{
    public const ERROR_CODE = 'HW_SERVICE_AUTH';

    public function onBeforeAction(Event $event)
    {
        $request = Context::getCurrent()->getRequest();
        $server = Context::getCurrent()->getServer();

        $allowed = ServiceKeys::allowedIps();
        if ($allowed !== [] && !in_array((string) $server->getRemoteAddr(), $allowed, true)) {
            return $this->deny('ip_not_allowed');
        }

        $signature = ServiceKeys::signature();
        if ($signature === null) {
            return $this->deny('not_configured');
        }

        $result = $signature->verify(
            $request->getHeader('X-Hw-Key-Id'),
            $request->getHeader('X-Hw-Timestamp'),
            $request->getHeader('X-Hw-Signature'),
            (string) $request->getRequestMethod(),
            (string) $request->getRequestUri(),
            (string) \file_get_contents('php://input'),
            time()
        );
        if (!$result->valid) {
            return $this->deny((string) $result->reason);
        }

        return null;
    }

    private function deny(string $reason): EventResult
    {
        // the reason goes to logs only, the caller gets a generic error
        \AddMessage2Log('hollywool.mobileapi auth denied: ' . $reason, 'hollywool.mobileapi');
        Context::getCurrent()->getResponse()->setStatus(401);
        $this->addError(new Error('Unauthorized', self::ERROR_CODE));

        return new EventResult(EventResult::ERROR, null, null, $this);
    }
}
