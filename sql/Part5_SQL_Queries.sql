-- PART 5: SQL VERIFICATION
-- Database: PostgreSQL
-- Reference date/time for this assessment: 2026-03-01 00:00
-- This file contains the four required queries and sixteen data-audit checks.
-- Run these queries after creating and populating the assessment tables.

-- ============================================================
-- SECTION 1: REQUIRED QUERIES
-- ============================================================

-- Query 1: Show every room with its confirmed booking count and total booked value, including rooms with no confirmed bookings.
SELECT
    r.id,
    r.room_number,
    r.room_type,
    COUNT(b.id) AS confirmed_booking_count,
    COALESCE(SUM(b.totalprice), 0) AS total_booked_value
FROM rooms r
LEFT JOIN bookings b
    ON r.id = b.room_id
   AND LOWER(b.status) = 'confirmed'
GROUP BY
    r.id,
    r.room_number,
    r.room_type
ORDER BY r.id;


-- Query 2: Find guests who have more than one booking using GROUP BY and HAVING.
SELECT
    g.id AS guest_id,
    g.firstname,
    g.lastname,
    g.email,
    COUNT(b.id) AS booking_count
FROM guests g
JOIN bookings b
    ON g.id = b.guest_id
GROUP BY
    g.id,
    g.firstname,
    g.lastname,
    g.email
HAVING COUNT(b.id) > 1
ORDER BY booking_count DESC;


-- Query 3: Find rooms free for every night from 2026-03-12 through the night of 2026-03-13; checkout on 2026-03-12 frees the room that day.
SELECT
    r.id,
    r.room_number,
    r.room_type
FROM rooms r
WHERE NOT EXISTS (
    SELECT 1
    FROM bookings b
    WHERE b.room_id = r.id
      AND LOWER(b.status) = 'confirmed'
      AND b.checkin < DATE '2026-03-14'
      AND b.checkout > DATE '2026-03-12'
)
ORDER BY r.id;


-- Query 4: Calculate the number of confirmed booking nights attributed to each room during March 2026, clipping stays to the month and excluding invalid date ranges.
SELECT
    r.id AS room_id,
    r.room_number,
    r.room_type,
    COALESCE(
        SUM(
            CASE
                WHEN b.id IS NOT NULL THEN
                    LEAST(b.checkout, DATE '2026-04-01')
                    - GREATEST(b.checkin, DATE '2026-03-01')
                ELSE 0
            END
        ),
        0
    ) AS march_nights_booked
FROM rooms r
LEFT JOIN bookings b
    ON r.id = b.room_id
   AND LOWER(b.status) = 'confirmed'
   AND b.checkin < DATE '2026-04-01'
   AND b.checkout > DATE '2026-03-01'
   AND b.checkout > b.checkin
GROUP BY
    r.id,
    r.room_number,
    r.room_type
ORDER BY r.id;


-- ============================================================
-- SECTION 2: DATA AUDIT QUERIES
-- ============================================================

-- Audit 1: Find bookings whose checkout date is earlier than or equal to their check-in date.
SELECT
    id AS booking_id,
    room_id,
    checkin,
    checkout,
    CASE
        WHEN checkout < checkin THEN 'Checkout before check-in'
        WHEN checkout = checkin THEN 'Zero-night booking'
    END AS issue
FROM bookings
WHERE checkout <= checkin
ORDER BY id;


-- Audit 2: Find bookings that reference a room or guest that does not exist.
SELECT
    b.id AS booking_id,
    b.room_id,
    b.guest_id,
    CASE
        WHEN r.id IS NULL AND g.id IS NULL THEN 'Missing room and guest'
        WHEN r.id IS NULL THEN 'Missing room'
        WHEN g.id IS NULL THEN 'Missing guest'
    END AS issue
FROM bookings b
LEFT JOIN rooms r
    ON b.room_id = r.id
LEFT JOIN guests g
    ON b.guest_id = g.id
WHERE r.id IS NULL
   OR g.id IS NULL
ORDER BY b.id;


-- Audit 3: Find room numbers assigned to more than one room record.
SELECT
    room_number,
    COUNT(*) AS duplicate_count,
    STRING_AGG(id::TEXT, ', ' ORDER BY id) AS room_ids
FROM rooms
GROUP BY room_number
HAVING COUNT(*) > 1
ORDER BY room_number;


-- Audit 4: Find rooms with a missing or non-positive nightly price.
SELECT
    id AS room_id,
    room_number,
    room_type,
    price_per_night
FROM rooms
WHERE price_per_night IS NULL
   OR price_per_night <= 0
ORDER BY id;


-- Audit 5: Find guest email addresses that do not match a basic email format.
SELECT
    id AS guest_id,
    firstname,
    lastname,
    email
FROM guests
WHERE email IS NULL
   OR email !~ '^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
ORDER BY id;


-- Audit 6: Find duplicate guest email addresses after trimming spaces and ignoring letter case.
SELECT
    LOWER(TRIM(email)) AS normalized_email,
    COUNT(*) AS duplicate_count,
    STRING_AGG(id::TEXT, ', ' ORDER BY id) AS guest_ids
FROM guests
WHERE email IS NOT NULL
GROUP BY LOWER(TRIM(email))
HAVING COUNT(*) > 1
ORDER BY normalized_email;


-- Audit 7: Find payment records that reference a booking that does not exist.
SELECT
    p.id AS payment_id,
    p.booking_id,
    p.amount,
    p.kind,
    p.status,
    p.paid_at
FROM payments p
LEFT JOIN bookings b
    ON p.booking_id = b.id
WHERE b.id IS NULL
ORDER BY p.id;


-- Audit 8: Find duplicate captured payments with the same booking, amount, kind, and payment timestamp.
SELECT
    booking_id,
    amount,
    kind,
    status,
    paid_at,
    COUNT(*) AS duplicate_count
FROM payments
WHERE LOWER(status) = 'captured'
GROUP BY
    booking_id,
    amount,
    kind,
    status,
    paid_at
HAVING COUNT(*) > 1
ORDER BY booking_id, paid_at;


-- Audit 9: Find bookings marked as deposit-paid that have no captured payment.
SELECT
    b.id AS booking_id,
    b.totalprice,
    b.depositpaid,
    COALESCE(
        SUM(
            CASE
                WHEN LOWER(p.status) = 'captured' THEN p.amount
                ELSE 0
            END
        ),
        0
    ) AS captured_payment_amount
FROM bookings b
LEFT JOIN payments p
    ON p.booking_id = b.id
WHERE b.depositpaid = TRUE
GROUP BY
    b.id,
    b.totalprice,
    b.depositpaid
HAVING COALESCE(
    SUM(
        CASE
            WHEN LOWER(p.status) = 'captured' THEN p.amount
            ELSE 0
        END
    ),
    0
) = 0
ORDER BY b.id;


-- Audit 10: Find bookings whose stored total price differs from room nightly price multiplied by the stay length.
SELECT
    b.id AS booking_id,
    r.room_number,
    r.price_per_night,
    b.checkin,
    b.checkout,
    b.totalprice,
    (r.price_per_night * (b.checkout - b.checkin)) AS expected_total
FROM bookings b
JOIN rooms r
    ON r.id = b.room_id
WHERE b.checkout > b.checkin
  AND r.price_per_night IS NOT NULL
  AND b.totalprice <> (r.price_per_night * (b.checkout - b.checkin))
ORDER BY b.id;


-- Audit 11: Find messages linked to guests that do not exist.
SELECT
    m.id AS message_id,
    m.guest_id,
    m.subject
FROM messages m
LEFT JOIN guests g
    ON m.guest_id = g.id
WHERE g.id IS NULL
ORDER BY m.id;


-- Audit 12: Find overlapping confirmed bookings for the same room, excluding invalid or zero-night date ranges.
SELECT
    b1.room_id,
    b1.id AS booking_id_1,
    b1.checkin AS checkin_1,
    b1.checkout AS checkout_1,
    b2.id AS booking_id_2,
    b2.checkin AS checkin_2,
    b2.checkout AS checkout_2
FROM bookings b1
JOIN bookings b2
    ON b1.room_id = b2.room_id
   AND b1.id < b2.id
   AND LOWER(b1.status) = 'confirmed'
   AND LOWER(b2.status) = 'confirmed'
   AND b1.checkin < b2.checkout
   AND b1.checkout > b2.checkin
   AND b1.checkout > b1.checkin
   AND b2.checkout > b2.checkin
ORDER BY
    b1.room_id,
    b1.id,
    b2.id;


-- Audit 13: Find booking records whose status uses inconsistent capitalization or is outside the expected values.
SELECT
    id AS booking_id,
    status
FROM bookings
WHERE status IS NULL
   OR status NOT IN ('confirmed', 'cancelled')
ORDER BY id;
