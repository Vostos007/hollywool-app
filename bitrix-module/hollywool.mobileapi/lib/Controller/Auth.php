<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Controller;

use Bitrix\Main\Mail\Event;
use Hollywool\MobileApi\Checkout\ModuleSettings;
use Hollywool\MobileApi\Domain\Checkout\ValidationException;
use Hollywool\MobileApi\Domain\User\LoginCodeMail;

/**
 * hollywool:mobileapi.auth.sendCode {email, code, ttlMinutes} -> {sent: true}
 *
 * Sends the app login code through the site's own mail (same sender and
 * deliverability as order mails), immediately, not via the agent queue.
 * The code is never logged. Generation, checking and rate limits are the BFF's.
 */
final class Auth extends ServiceController
{
    public function sendCodeAction(): ?array
    {
        try {
            $mail = LoginCodeMail::fromArray($this->jsonBody());
        } catch (ValidationException $e) {
            return $this->fail('HW_VALIDATION', 'Invalid request', 400, ['fields' => $e->errors]);
        }
        $result = Event::sendImmediate([
            'EVENT_NAME' => LoginCodeMail::EVENT_NAME,
            'LID' => ModuleSettings::siteId(),
            'C_FIELDS' => $mail->fields(),
            'DUPLICATE' => 'N',
        ]);
        // Event::SEND_RESULT_SUCCESS = 'Y'; anything else means no template or the mailer failed
        if ($result !== Event::SEND_RESULT_SUCCESS) {
            return $this->fail('HW_MAIL_FAILED', 'Code was not sent', 502);
        }

        return ['sent' => true];
    }
}
