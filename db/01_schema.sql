-- =====================================================================
--  Информационная система «Гостиница» — схема базы данных PostgreSQL
-- =====================================================================

-- Расширение нужно для ограничения EXCLUDE (int = и диапазон && в одном индексе)
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- ---------- Категории номеров ----------
CREATE TABLE room_types (
    id               SERIAL PRIMARY KEY,
    name             VARCHAR(100) NOT NULL UNIQUE,
    capacity         INT NOT NULL CHECK (capacity BETWEEN 1 AND 10),
    price_per_night  NUMERIC(10,2) NOT NULL CHECK (price_per_night > 0),
    description      TEXT
);

-- ---------- Номера ----------
CREATE TABLE rooms (
    id       SERIAL PRIMARY KEY,
    number   VARCHAR(10) NOT NULL UNIQUE,
    floor    INT NOT NULL CHECK (floor BETWEEN 1 AND 50),
    type_id  INT NOT NULL REFERENCES room_types(id) ON DELETE RESTRICT,
    status   VARCHAR(20) NOT NULL DEFAULT 'ok' CHECK (status IN ('ok', 'repair'))
);

-- ---------- Гости ----------
CREATE TABLE guests (
    id          SERIAL PRIMARY KEY,
    full_name   VARCHAR(200) NOT NULL,
    passport    VARCHAR(20)  NOT NULL UNIQUE CHECK (passport ~ '^\d{4} \d{6}$'),
    birth_date  DATE CHECK (birth_date <= CURRENT_DATE - INTERVAL '18 years'),
    phone       VARCHAR(30),
    email       VARCHAR(150) CHECK (email IS NULL OR email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    created_at  DATE NOT NULL DEFAULT CURRENT_DATE
);

-- ---------- Дополнительные услуги ----------
CREATE TABLE services (
    id     SERIAL PRIMARY KEY,
    name   VARCHAR(100) NOT NULL UNIQUE,
    price  NUMERIC(10,2) NOT NULL CHECK (price >= 0)
);

-- ---------- Бронирования ----------
CREATE TABLE bookings (
    id               SERIAL PRIMARY KEY,
    room_id          INT  NOT NULL REFERENCES rooms(id)  ON DELETE RESTRICT,
    guest_id         INT  NOT NULL REFERENCES guests(id) ON DELETE RESTRICT,
    check_in         DATE NOT NULL,
    check_out        DATE NOT NULL,
    guests_count     INT  NOT NULL DEFAULT 1 CHECK (guests_count >= 1),
    status           VARCHAR(20) NOT NULL DEFAULT 'booked'
                     CHECK (status IN ('booked', 'checked_in', 'checked_out', 'cancelled')),
    price_per_night  NUMERIC(10,2) NOT NULL DEFAULT 0,   -- цена фиксируется на момент брони
    total_cost       NUMERIC(12,2) NOT NULL DEFAULT 0,   -- пересчитывается триггерами
    created_at       TIMESTAMP NOT NULL DEFAULT now(),
    CONSTRAINT chk_dates CHECK (check_out > check_in),
    -- Один номер нельзя забронировать на пересекающиеся даты (отменённые не считаются)
    CONSTRAINT no_overlap EXCLUDE USING gist (
        room_id WITH =,
        daterange(check_in, check_out, '[)') WITH &&
    ) WHERE (status <> 'cancelled')
);

-- Услуги, оказанные в рамках брони (многие-ко-многим)
CREATE TABLE booking_services (
    id          SERIAL PRIMARY KEY,
    booking_id  INT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
    service_id  INT NOT NULL REFERENCES services(id) ON DELETE RESTRICT,
    quantity    INT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    price       NUMERIC(10,2) NOT NULL DEFAULT 0,   -- цена на момент оказания
    added_at    TIMESTAMP NOT NULL DEFAULT now()
);

-- ---------- Пользователи системы (администраторы) ----------
CREATE TABLE users (
    id             SERIAL PRIMARY KEY,
    username       VARCHAR(50)  NOT NULL UNIQUE,
    password_hash  VARCHAR(255) NOT NULL,
    role           VARCHAR(20)  NOT NULL DEFAULT 'manager'
                   CHECK (role IN ('admin', 'manager'))
);

-- ---------- Индексы ----------
CREATE INDEX idx_rooms_type        ON rooms (type_id);
CREATE INDEX idx_bookings_guest    ON bookings (guest_id);
CREATE INDEX idx_bookings_dates    ON bookings (check_in, check_out);
CREATE INDEX idx_bookings_active   ON bookings (room_id) WHERE status IN ('booked', 'checked_in');
CREATE INDEX idx_guests_name       ON guests (lower(full_name));
CREATE INDEX idx_bs_booking        ON booking_services (booking_id);

-- =====================================================================
--  Триггеры
-- =====================================================================

-- Перед созданием брони: проверки и фиксация цены
CREATE OR REPLACE FUNCTION trg_booking_insert() RETURNS TRIGGER AS $$
DECLARE
    v_room rooms%ROWTYPE;
    v_type room_types%ROWTYPE;
BEGIN
    SELECT * INTO v_room FROM rooms WHERE id = NEW.room_id;
    SELECT * INTO v_type FROM room_types WHERE id = v_room.type_id;

    IF v_room.status = 'repair' THEN
        RAISE EXCEPTION 'Номер % на ремонте — бронирование невозможно', v_room.number;
    END IF;
    IF NEW.guests_count > v_type.capacity THEN
        RAISE EXCEPTION 'В номер «%» помещается не больше % чел.', v_type.name, v_type.capacity;
    END IF;
    IF NEW.status = 'booked' AND NEW.check_in < CURRENT_DATE THEN
        RAISE EXCEPTION 'Нельзя бронировать на прошедшую дату';
    END IF;

    NEW.price_per_night := v_type.price_per_night;
    NEW.total_cost      := (NEW.check_out - NEW.check_in) * v_type.price_per_night;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER bookings_before_insert
    BEFORE INSERT ON bookings
    FOR EACH ROW EXECUTE FUNCTION trg_booking_insert();

-- Смена статуса: допустимы только переходы
--   booked -> checked_in | cancelled,  checked_in -> checked_out
CREATE OR REPLACE FUNCTION trg_booking_status() RETURNS TRIGGER AS $$
BEGIN
    IF OLD.status = NEW.status THEN
        RETURN NEW;
    END IF;
    IF NOT ((OLD.status = 'booked'     AND NEW.status IN ('checked_in', 'cancelled')) OR
            (OLD.status = 'checked_in' AND NEW.status = 'checked_out')) THEN
        RAISE EXCEPTION 'Недопустимая смена статуса: % → %', OLD.status, NEW.status;
    END IF;
    IF NEW.status = 'checked_in' AND OLD.check_in > CURRENT_DATE THEN
        RAISE EXCEPTION 'Заселение возможно не раньше %', to_char(OLD.check_in, 'DD.MM.YYYY');
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER bookings_before_status
    BEFORE UPDATE OF status ON bookings
    FOR EACH ROW EXECUTE FUNCTION trg_booking_status();

-- Перед добавлением услуги: бронь должна быть активной, цена фиксируется
CREATE OR REPLACE FUNCTION trg_service_insert() RETURNS TRIGGER AS $$
DECLARE
    v_status VARCHAR;
BEGIN
    SELECT status INTO v_status FROM bookings WHERE id = NEW.booking_id;
    IF v_status NOT IN ('booked', 'checked_in') THEN
        RAISE EXCEPTION 'Услуги можно добавлять только к активной брони';
    END IF;
    SELECT price INTO NEW.price FROM services WHERE id = NEW.service_id;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER booking_services_before_insert
    BEFORE INSERT ON booking_services
    FOR EACH ROW EXECUTE FUNCTION trg_service_insert();

-- После изменения услуг: пересчитать итоговую стоимость брони
CREATE OR REPLACE FUNCTION trg_recalc_total() RETURNS TRIGGER AS $$
DECLARE
    v_id INT := COALESCE(NEW.booking_id, OLD.booking_id);
BEGIN
    UPDATE bookings b
       SET total_cost = (b.check_out - b.check_in) * b.price_per_night
                      + COALESCE((SELECT sum(price * quantity) FROM booking_services
                                   WHERE booking_id = v_id), 0)
     WHERE b.id = v_id;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER booking_services_after_change
    AFTER INSERT OR UPDATE OR DELETE ON booking_services
    FOR EACH ROW EXECUTE FUNCTION trg_recalc_total();

-- =====================================================================
--  Представления
-- =====================================================================

-- Брони со всеми связанными данными
CREATE VIEW v_bookings AS
SELECT b.id, b.check_in, b.check_out, b.check_out - b.check_in AS nights,
       b.guests_count, b.status, b.price_per_night, b.total_cost, b.created_at,
       r.id AS room_id, r.number AS room_number, t.name AS room_type,
       g.id AS guest_id, g.full_name AS guest, g.phone
  FROM bookings b
  JOIN rooms r      ON r.id = b.room_id
  JOIN room_types t ON t.id = r.type_id
  JOIN guests g     ON g.id = b.guest_id;

-- Состояние номеров на сегодня
CREATE VIEW v_rooms_today AS
SELECT r.id, r.number, r.floor, r.status AS tech_status,
       t.id AS type_id, t.name AS room_type, t.capacity, t.price_per_night,
       CASE WHEN r.status = 'repair' THEN 'repair'
            WHEN cur.id IS NOT NULL   THEN 'occupied'
            ELSE 'free' END AS state,
       cur.id AS booking_id, cur.check_out AS busy_until, g.full_name AS guest
  FROM rooms r
  JOIN room_types t ON t.id = r.type_id
  LEFT JOIN bookings cur ON cur.room_id = r.id
        AND cur.status IN ('booked', 'checked_in')
        AND CURRENT_DATE >= cur.check_in AND CURRENT_DATE < cur.check_out
  LEFT JOIN guests g ON g.id = cur.guest_id;

-- Выручка по месяцам (по дате выезда, только завершённые)
CREATE VIEW v_revenue_monthly AS
SELECT date_trunc('month', check_out)::date AS month,
       count(*)                               AS bookings,
       sum(check_out - check_in)              AS nights,
       sum(total_cost)                        AS revenue
  FROM bookings
 WHERE status = 'checked_out'
 GROUP BY 1
 ORDER BY 1 DESC;

-- Загрузка по категориям номеров за последние 30 дней
CREATE VIEW v_type_stats AS
SELECT t.id, t.name, t.capacity, t.price_per_night,
       (SELECT count(*) FROM rooms r WHERE r.type_id = t.id) AS rooms,
       (SELECT count(*) FROM bookings b JOIN rooms r ON r.id = b.room_id
         WHERE r.type_id = t.id AND b.status <> 'cancelled')   AS bookings,
       (SELECT COALESCE(sum(b.total_cost), 0) FROM bookings b JOIN rooms r ON r.id = b.room_id
         WHERE r.type_id = t.id AND b.status = 'checked_out')  AS revenue
  FROM room_types t
 ORDER BY t.price_per_night;

-- =====================================================================
--  Функции
-- =====================================================================

-- Свободные номера на период для заданного числа гостей
CREATE OR REPLACE FUNCTION free_rooms(p_from DATE, p_to DATE, p_guests INT DEFAULT 1)
RETURNS TABLE (room_id INT, number VARCHAR, floor INT, room_type VARCHAR,
               capacity INT, price_per_night NUMERIC, total NUMERIC) AS $$
    SELECT r.id, r.number, r.floor, t.name, t.capacity, t.price_per_night,
           (p_to - p_from) * t.price_per_night
      FROM rooms r
      JOIN room_types t ON t.id = r.type_id
     WHERE r.status = 'ok'
       AND t.capacity >= p_guests
       AND NOT EXISTS (
            SELECT 1 FROM bookings b
             WHERE b.room_id = r.id AND b.status <> 'cancelled'
               AND daterange(b.check_in, b.check_out) && daterange(p_from, p_to))
     ORDER BY t.price_per_night, r.number;
$$ LANGUAGE sql STABLE;

-- Статистика по гостю
CREATE OR REPLACE FUNCTION guest_stats(p_guest INT)
RETURNS TABLE (visits BIGINT, nights BIGINT, spent NUMERIC, upcoming BIGINT) AS $$
    SELECT count(*) FILTER (WHERE status = 'checked_out'),
           COALESCE(sum(check_out - check_in) FILTER (WHERE status = 'checked_out'), 0),
           COALESCE(sum(total_cost)           FILTER (WHERE status = 'checked_out'), 0),
           count(*) FILTER (WHERE status = 'booked')
      FROM bookings WHERE guest_id = p_guest;
$$ LANGUAGE sql STABLE;
