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

    /** @return list<string> */
    private function sqlStatements(string $file): array
    {
        $sql = (string) file_get_contents($file);

        return array_values(array_filter(array_map('trim', explode(';', $sql))));
    }
}
