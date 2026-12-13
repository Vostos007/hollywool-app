<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Controller;

use Hollywool\MobileApi\Domain\Outbox\ChangesPage;
use Hollywool\MobileApi\Outbox\OutboxRepository;

/**
 * hollywool:mobileapi.changes.list  {since: "<cursor>", limit: 500}
 * hollywool:mobileapi.changes.head  {} -> current cursor (for the first full load)
 */
final class Changes extends ServiceController
{
    public function listAction(): ?array
    {
        $body = $this->jsonBody();
        $since = $body['since'] ?? '0';
        if (!is_string($since) || !preg_match('/^\d{1,19}$/', $since)) {
            return $this->fail('HW_BAD_CURSOR', 'Bad cursor', 400);
        }
        $limit = ChangesPage::normalizeLimit((int) ($body['limit'] ?? 500));
        $rows = OutboxRepository::after((int) $since, $limit + 1);

        return ChangesPage::fromRows((int) $since, $limit, $rows)->toArray();
    }

    public function headAction(): array
    {
        return ['cursor' => (string) OutboxRepository::maxId()];
    }
}
