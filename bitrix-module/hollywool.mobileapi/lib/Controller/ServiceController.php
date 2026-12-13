<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Controller;

use Bitrix\Main\Engine\ActionFilter\Csrf;
use Bitrix\Main\Engine\ActionFilter\HttpMethod;
use Bitrix\Main\Engine\Controller;
use Bitrix\Main\Error;
use Hollywool\MobileApi\Security\ServiceAuthFilter;

/**
 * Base for all module controllers. Called only by the BFF, server to server:
 * no Bitrix session, no CSRF token, POST + JSON body, HMAC signature instead.
 *
 * URL: /bitrix/services/main/ajax.php?action=hollywool:mobileapi.<controller>.<action>
 */
abstract class ServiceController extends Controller
{
    protected function getDefaultPreFilters(): array
    {
        return [
            new HttpMethod([HttpMethod::METHOD_POST]),
            // Bitrix adds a CSRF check to every POST action unless a Csrf filter is
            // already listed; server-to-server calls have no session, the HMAC replaces it
            new Csrf(false),
            new ServiceAuthFilter(),
        ];
    }

    /** @return array<string, mixed> */
    protected function jsonBody(): array
    {
        $raw = (string) \file_get_contents('php://input');
        if ($raw === '') {
            return [];
        }
        try {
            $data = json_decode($raw, true, 32, JSON_THROW_ON_ERROR);
        } catch (\JsonException) {
            $this->addError(new Error('Body is not valid JSON', 'HW_BAD_JSON'));

            return [];
        }

        return is_array($data) ? $data : [];
    }

    protected function fail(string $code, string $message, int $httpStatus, array $details = []): ?array
    {
        \Bitrix\Main\Context::getCurrent()->getResponse()->setStatus($httpStatus);
        $this->addError(new Error($message, $code, $details));

        return null;
    }
}
