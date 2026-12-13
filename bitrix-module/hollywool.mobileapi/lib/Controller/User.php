<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Controller;

use Bitrix\Main\Config\Option;
use Bitrix\Main\Type\DateTime;
use Bitrix\Main\UserTable;
use Hollywool\MobileApi\Domain\Checkout\ValidationException;
use Hollywool\MobileApi\Domain\User\ResolveRequest;

/**
 * hollywool:mobileapi.user.resolve {email, name?, phone?} -> {userId, created}
 *
 * The BFF calls this ONLY after it has verified the e-mail itself (one-time
 * code or Sber ID). The app account is the site account with that e-mail, so
 * order history, bonuses and coupons are shared. Inactive and staff accounts
 * are never returned: a shop admin must not get app tokens through an e-mail code.
 */
final class User extends ServiceController
{
    /** Groups whose members are staff: administrators and anyone with admin-panel access. */
    private const ADMIN_GROUP_ID = 1;

    public function resolveAction(): ?array
    {
        try {
            $req = ResolveRequest::fromArray($this->jsonBody());
        } catch (ValidationException $e) {
            return $this->fail('HW_VALIDATION', 'Invalid request', 400, ['fields' => $e->errors]);
        }

        $rows = UserTable::getList([
            'select' => ['ID', 'LOGIN', 'ACTIVE', 'LAST_LOGIN', 'EXTERNAL_AUTH_ID'],
            'filter' => ['=EMAIL' => $req->email],
            'order' => ['ID' => 'ASC'],
            'limit' => 20,
        ])->fetchAll();

        $candidates = [];
        $blocked = false;
        foreach ($rows as $r) {
            $id = (int) $r['ID'];
            if ($r['ACTIVE'] !== 'Y' || (string) $r['EXTERNAL_AUTH_ID'] !== '') {
                // blocked accounts and technical ones (imports, bots) are not buyers
                $blocked = $blocked || $r['ACTIVE'] !== 'Y';
                continue;
            }
            if ($this->isStaff($id)) {
                return $this->fail('HW_STAFF_ACCOUNT', 'This account cannot sign in to the app', 403);
            }
            $candidates[] = [
                'id' => $id,
                'login' => (string) $r['LOGIN'],
                'lastLogin' => $r['LAST_LOGIN'] instanceof DateTime ? $r['LAST_LOGIN']->getTimestamp() : null,
            ];
        }

        $userId = ResolveRequest::pick($req->email, $candidates);
        if ($userId !== null) {
            return ['userId' => $userId, 'created' => false, 'ambiguous' => count($candidates) > 1];
        }
        if ($blocked) {
            return $this->fail('HW_ACCOUNT_BLOCKED', 'Account is blocked', 403);
        }

        return $this->createBuyer($req);
    }

    private function createBuyer(ResolveRequest $req): ?array
    {
        $groups = array_values(array_filter(array_map(
            'intval',
            explode(',', (string) Option::get('main', 'new_user_registration_def_group', ''))
        ), static fn (int $g): bool => $g > 0 && $g !== self::ADMIN_GROUP_ID));

        $user = new \CUser();
        $password = bin2hex(random_bytes(24)); // never used: the app signs in by code, the site by "forgot password"
        $id = $user->Add([
            'LOGIN' => $req->email,
            'EMAIL' => $req->email,
            'NAME' => $req->name ?? '',
            'PERSONAL_PHONE' => $req->phone ?? '',
            'ACTIVE' => 'Y',
            'PASSWORD' => $password,
            'CONFIRM_PASSWORD' => $password,
            'GROUP_ID' => $groups,
            'LID' => \Hollywool\MobileApi\Checkout\ModuleSettings::siteId(),
        ]);
        if (!$id) {
            \AddMessage2Log('hollywool.mobileapi user.resolve add failed: ' . strip_tags((string) $user->LAST_ERROR), 'hollywool.mobileapi');

            return $this->fail('HW_USER_CREATE_FAILED', 'Account could not be created', 409);
        }

        return ['userId' => (int) $id, 'created' => true, 'ambiguous' => false];
    }

    private function isStaff(int $userId): bool
    {
        $groups = array_map('intval', \CUser::GetUserGroup($userId));
        if (in_array(self::ADMIN_GROUP_ID, $groups, true)) {
            return true;
        }
        $extra = array_map('intval', explode(',', (string) Option::get('hollywool.mobileapi', 'staff_group_ids', '')));

        return array_intersect($groups, array_filter($extra)) !== [];
    }
}
