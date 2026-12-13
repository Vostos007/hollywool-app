<?php

declare(strict_types=1);

namespace Hollywool\MobileApi\Domain\Idempotency;

/**
 * What to do with an order-create request given its Idempotency-Key.
 */
enum Decision: string
{
    /** No record: insert a pending record and create the order. */
    case Proceed = 'proceed';
    /** Pending record whose lease expired with no order: the earlier attempt rolled back, take it over. */
    case TakeOver = 'take_over';
    /** Same key and same body already done: return the stored response, create nothing. */
    case Replay = 'replay';
    /** Same key is being processed right now: 409, the client retries later. */
    case InProgress = 'in_progress';
    /** Same key with a different body: 422, it is a client bug. */
    case Mismatch = 'mismatch';
}
