-- Тестовые данные

INSERT INTO room_types (name, capacity, price_per_night, description) VALUES
 ('Одноместный стандарт', 1,  2500, 'Односпальная кровать, душ, рабочий стол.'),
 ('Двухместный стандарт', 2,  3800, 'Две односпальные или одна двуспальная кровать.'),
 ('Семейный',             4,  5500, 'Две комнаты, двуспальная кровать и диван.'),
 ('Полулюкс',             2,  7000, 'Увеличенная площадь, зона отдыха, мини-бар.'),
 ('Люкс',                 3, 11000, 'Гостиная и спальня, ванна, вид на город.');

INSERT INTO rooms (number, floor, type_id, status) VALUES
 ('101', 1, 1, 'ok'),     -- 1
 ('102', 1, 1, 'ok'),     -- 2
 ('103', 1, 2, 'ok'),     -- 3
 ('104', 1, 2, 'ok'),     -- 4
 ('105', 1, 2, 'ok'),     -- 5
 ('106', 1, 1, 'repair'), -- 6
 ('201', 2, 2, 'ok'),     -- 7
 ('202', 2, 2, 'ok'),     -- 8
 ('203', 2, 3, 'ok'),     -- 9
 ('204', 2, 3, 'ok'),     -- 10
 ('205', 2, 4, 'ok'),     -- 11
 ('301', 3, 4, 'ok'),     -- 12
 ('302', 3, 5, 'ok'),     -- 13
 ('303', 3, 5, 'ok'),     -- 14
 ('304', 3, 3, 'ok');     -- 15

INSERT INTO guests (full_name, passport, birth_date, phone, email, created_at) VALUES
 ('Орлов Андрей Николаевич',     '4510 123456', '1985-04-12', '+7 916 101-01-01', 'orlov@mail.ru',     CURRENT_DATE - 95),
 ('Белова Ольга Игоревна',       '4511 234567', '1990-07-23', '+7 916 202-02-02', 'belova@yandex.ru',  CURRENT_DATE - 85),
 ('Григорьев Сергей Петрович',   '4005 345678', '1978-11-02', '+7 921 303-03-03', NULL,                CURRENT_DATE - 75),
 ('Новикова Татьяна Юрьевна',    '4512 456789', '1995-02-17', '+7 916 404-04-04', 'novikova@gmail.com',CURRENT_DATE - 65),
 ('Фёдоров Максим Олегович',     '4613 567890', '1988-09-30', '+7 903 505-05-05', 'fedorov@mail.ru',   CURRENT_DATE - 50),
 ('Лебедева Ирина Васильевна',   '4514 678901', '1982-06-05', '+7 903 606-06-06', 'lebedeva@ya.ru',    CURRENT_DATE - 40),
 ('Козлов Артём Денисович',      '6015 789012', '1992-12-11', '+7 918 707-07-07', 'kozlov@gmail.com',  CURRENT_DATE - 25),
 ('Соколова Дарья Андреевна',    '4016 890123', '1999-03-08', '+7 911 808-08-08', 'sokolova@mail.ru',  CURRENT_DATE - 15),
 ('Павлов Николай Сергеевич',    '4517 901234', '1975-08-19', '+7 916 909-09-09', NULL,                CURRENT_DATE - 10),
 ('Егорова Алина Романовна',     '4518 012345', '2001-01-25', '+7 926 010-10-10', 'egorova@yandex.ru', CURRENT_DATE - 4);

INSERT INTO services (name, price) VALUES
 ('Завтрак', 600), ('Ужин', 900), ('Трансфер из аэропорта', 1500),
 ('Прачечная', 400), ('СПА', 2500), ('Парковка (сутки)', 300);

-- Прошлые проживания: сначала «заселены», потом добавляем услуги и выселяем
INSERT INTO bookings (room_id, guest_id, check_in, check_out, guests_count, status) VALUES
 (1,  1, CURRENT_DATE - 90, CURRENT_DATE - 86, 1, 'checked_in'),  -- 1
 (3,  2, CURRENT_DATE - 80, CURRENT_DATE - 75, 2, 'checked_in'),  -- 2
 (9,  3, CURRENT_DATE - 70, CURRENT_DATE - 63, 4, 'checked_in'),  -- 3
 (13, 4, CURRENT_DATE - 60, CURRENT_DATE - 57, 2, 'checked_in'),  -- 4
 (12, 5, CURRENT_DATE - 45, CURRENT_DATE - 40, 2, 'checked_in'),  -- 5
 (4,  6, CURRENT_DATE - 35, CURRENT_DATE - 30, 1, 'checked_in'),  -- 6
 (7,  1, CURRENT_DATE - 25, CURRENT_DATE - 22, 2, 'checked_in'),  -- 7
 (10, 7, CURRENT_DATE - 20, CURRENT_DATE - 14, 3, 'checked_in'),  -- 8
 (14, 8, CURRENT_DATE - 12, CURRENT_DATE - 9,  2, 'checked_in'),  -- 9
 (2,  9, CURRENT_DATE - 8,  CURRENT_DATE - 5,  1, 'checked_in');  -- 10

INSERT INTO booking_services (booking_id, service_id, quantity) VALUES
 (1, 1, 4), (2, 1, 10), (2, 3, 1), (3, 1, 28), (3, 2, 7), (4, 5, 2), (4, 1, 6),
 (5, 3, 2), (5, 1, 10), (6, 4, 2), (7, 6, 3), (8, 1, 18), (8, 6, 6), (9, 5, 1), (10, 1, 3);

UPDATE bookings SET status = 'checked_out' WHERE id <= 10;

-- Сейчас проживают
INSERT INTO bookings (room_id, guest_id, check_in, check_out, guests_count, status) VALUES
 (3,  3,  CURRENT_DATE - 2, CURRENT_DATE + 3, 2, 'checked_in'),  -- 11
 (9,  7,  CURRENT_DATE - 1, CURRENT_DATE + 4, 4, 'checked_in'),  -- 12
 (12, 10, CURRENT_DATE - 3, CURRENT_DATE + 1, 1, 'checked_in'),  -- 13
 (13, 2,  CURRENT_DATE - 1, CURRENT_DATE + 2, 2, 'checked_in');  -- 14

INSERT INTO booking_services (booking_id, service_id, quantity) VALUES
 (11, 1, 4), (12, 1, 8), (12, 6, 1), (13, 3, 1), (14, 5, 2);

-- Будущие брони (одна — заезд сегодня)
INSERT INTO bookings (room_id, guest_id, check_in, check_out, guests_count) VALUES
 (7,  4, CURRENT_DATE,     CURRENT_DATE + 2,  2),  -- 15
 (4,  9, CURRENT_DATE + 1, CURRENT_DATE + 3,  1),  -- 16
 (1,  5, CURRENT_DATE + 3, CURRENT_DATE + 6,  1),  -- 17
 (11, 6, CURRENT_DATE + 5, CURRENT_DATE + 10, 2),  -- 18
 (14, 8, CURRENT_DATE + 10,CURRENT_DATE + 14, 3),  -- 19
 (8,  1, CURRENT_DATE + 2, CURRENT_DATE + 4,  2);  -- 20

INSERT INTO booking_services (booking_id, service_id, quantity) VALUES (18, 3, 1);

UPDATE bookings SET status = 'cancelled' WHERE id = 20;
