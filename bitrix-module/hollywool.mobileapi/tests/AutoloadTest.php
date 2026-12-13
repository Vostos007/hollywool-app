<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Tests;

use PHPUnit\Framework\TestCase;

/**
 * Bitrix asks for controller classes in lower case ("…\Controller\changes");
 * the module autoloader must find files regardless of case.
 */
final class AutoloadTest extends TestCase
{
    public function testLowerCaseClassNamesResolve(): void
    {
        require_once dirname(__DIR__) . '/include.php';
        self::assertTrue(class_exists('\\hollywool\\mobileapi\\domain\\outbox\\changespage'));
        self::assertTrue(class_exists('Hollywool\\MobileApi\\Domain\\user\\LOGINCODEMAIL'));
        self::assertFalse(class_exists('Hollywool\\MobileApi\\Domain\\NoSuchClass'));
    }

    public function testEveryLibFileHasMatchingClassName(): void
    {
        $base = dirname(__DIR__) . '/lib/';
        $it = new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator($base, \FilesystemIterator::SKIP_DOTS));
        $checked = 0;
        foreach ($it as $file) {
            if (!$file instanceof \SplFileInfo || $file->getExtension() !== 'php') {
                continue;
            }
            $rel = substr($file->getPathname(), strlen($base), -4);
            $expected = 'Hollywool\\MobileApi\\' . str_replace('/', '\\', $rel);
            $src = (string) file_get_contents($file->getPathname());
            preg_match('/^namespace\s+([^;]+);/m', $src, $ns);
            preg_match('/^(?:final\s+|abstract\s+)?(?:class|interface|enum)\s+(\w+)/m', $src, $cls);
            self::assertSame($expected, ($ns[1] ?? '') . '\\' . ($cls[1] ?? ''), $rel);
            ++$checked;
        }
        self::assertGreaterThan(20, $checked);
    }
}
