<?php

/**
 * Autoload for the module's classes.
 *
 * Bitrix resolves the action "hollywool:mobileapi.changes.list" to the class
 * name "\Hollywool\MobileApi\Controller\changes" (lower case). PHP class names
 * are case-insensitive but file paths on Linux are not, so classes are looked up
 * through a case-insensitive map of lib/ built once per process.
 */
spl_autoload_register(static function (string $class): void {
    static $map = null;
    $prefix = 'hollywool\\mobileapi\\';
    $lower = strtolower(ltrim($class, '\\'));
    if (!str_starts_with($lower, $prefix)) {
        return;
    }
    if ($map === null) {
        $map = [];
        $base = __DIR__ . '/lib/';
        $it = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($base, FilesystemIterator::SKIP_DOTS));
        foreach ($it as $file) {
            if ($file->isFile() && $file->getExtension() === 'php') {
                $rel = substr($file->getPathname(), strlen($base), -4);
                $map[strtolower(str_replace('/', '\\', $rel))] = $file->getPathname();
            }
        }
    }
    $key = substr($lower, strlen($prefix));
    if (isset($map[$key])) {
        require_once $map[$key];
    }
});
