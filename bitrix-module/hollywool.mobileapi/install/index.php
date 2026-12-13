<?php

use Bitrix\Main\Application;
use Bitrix\Main\EventManager;
use Bitrix\Main\Localization\Loc;
use Bitrix\Main\ModuleManager;

Loc::loadMessages(__FILE__);

/**
 * Install: tables, catalog change handlers (outbox), cleanup agents.
 * Uninstall removes handlers and agents but keeps the tables.
 */
class hollywool_mobileapi extends CModule
{
    public $MODULE_ID = 'hollywool.mobileapi';
    public $MODULE_VERSION;
    public $MODULE_VERSION_DATE;
    public $MODULE_NAME;
    public $MODULE_DESCRIPTION;
    public $PARTNER_NAME = 'Hollywool';
    public $PARTNER_URI = '';

    public function __construct()
    {
        $arModuleVersion = [];
        include __DIR__ . '/version.php';
        $this->MODULE_VERSION = $arModuleVersion['VERSION'];
        $this->MODULE_VERSION_DATE = $arModuleVersion['VERSION_DATE'];
        $this->MODULE_NAME = Loc::getMessage('HW_MOBILEAPI_NAME');
        $this->MODULE_DESCRIPTION = Loc::getMessage('HW_MOBILEAPI_DESCRIPTION');
    }

    public function DoInstall()
    {
        $this->InstallDB();
        ModuleManager::registerModule($this->MODULE_ID);
        $this->InstallEvents();
        $this->installAgents();
        $this->installMailEvent();
    }

    public function DoUninstall()
    {
        $this->UnInstallEvents();
        \CAgent::RemoveModuleAgents($this->MODULE_ID);
        ModuleManager::unRegisterModule($this->MODULE_ID);
        // tables are kept: dropping the outbox would force a full catalog reload in the BFF
    }

    public function InstallDB()
    {
        $conn = Application::getConnection();
        foreach ($this->sqlStatements(__DIR__ . '/db/mysql/install.sql') as $sql) {
            $conn->queryExecute($sql);
        }

        return true;
    }

    public function InstallEvents()
    {
        require_once dirname(__DIR__) . '/include.php';
        $em = EventManager::getInstance();
        foreach (\Hollywool\MobileApi\Outbox\EventHandlers::registrations() as [$from, $event, $method]) {
            $em->registerEventHandler($from, $event, $this->MODULE_ID, \Hollywool\MobileApi\Outbox\EventHandlers::class, $method, 1000);
        }

        return true;
    }

    public function UnInstallEvents()
    {
        require_once dirname(__DIR__) . '/include.php';
        $em = EventManager::getInstance();
        foreach (\Hollywool\MobileApi\Outbox\EventHandlers::registrations() as [$from, $event, $method]) {
            $em->unRegisterEventHandler($from, $event, $this->MODULE_ID, \Hollywool\MobileApi\Outbox\EventHandlers::class, $method);
        }

        return true;
    }

    private function installAgents(): void
    {
        \CAgent::AddAgent('\\Hollywool\\MobileApi\\Outbox\\OutboxRepository::cleanupAgent();', $this->MODULE_ID, 'N', 86400);
        \CAgent::AddAgent('\\Hollywool\\MobileApi\\Idempotency\\IdempotencyStore::cleanupAgent();', $this->MODULE_ID, 'N', 86400);
    }

    /** Mail event for app login codes; idempotent, keeps a template edited by the shop. */
    public function installMailEvent(): void
    {
        $name = 'HW_MOBILE_LOGIN_CODE';
        if (!\CEventType::GetList(['TYPE_ID' => $name, 'LID' => 'ru'])->Fetch()) {
            (new \CEventType())->Add([
                'LID' => 'ru',
                'EVENT_NAME' => $name,
                'NAME' => 'Код входа в мобильное приложение',
                'DESCRIPTION' => "#EMAIL_TO# - e-mail покупателя\n#CODE# - код входа\n#TTL_MINUTES# - срок действия, минут",
            ]);
        }
        if (!\CEventMessage::GetList('id', 'asc', ['TYPE_ID' => $name])->Fetch()) {
            $sites = [];
            $rs = \CSite::GetList('sort', 'asc', ['ACTIVE' => 'Y']);
            while ($site = $rs->Fetch()) {
                $sites[] = $site['LID'];
            }
            (new \CEventMessage())->Add([
                'ACTIVE' => 'Y',
                'EVENT_NAME' => $name,
                'LID' => $sites,
                'EMAIL_FROM' => '#DEFAULT_EMAIL_FROM#',
                'EMAIL_TO' => '#EMAIL_TO#',
                'SUBJECT' => 'Код входа в приложение Hollywool: #CODE#',
                'BODY_TYPE' => 'text',
                'MESSAGE' => "Код входа в приложение Hollywool: #CODE#\n\nКод действует #TTL_MINUTES# мин. Никому его не сообщай.\nЕсли ты не входил в приложение, просто удали это письмо.",
            ]);
        }
    }

    /** @return list<string> */
    private function sqlStatements(string $file): array
    {
        $sql = (string) file_get_contents($file);

        return array_values(array_filter(array_map('trim', explode(';', $sql))));
    }
}
