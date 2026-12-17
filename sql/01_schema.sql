-- =====================================================================
--  VACCINATION DRIVE TRACKER  -  01_schema.sql
--  Table creation (DDL), triggers, views and stored procedure
--  Database: MySQL 8.x
--  Run this file first, then 02_data.sql, then 03_queries.sql
-- =====================================================================

DROP DATABASE IF EXISTS vaccination_drive;
CREATE DATABASE vaccination_drive;
USE vaccination_drive;

-- ---------------------------------------------------------------------
-- 1. CITIZEN : a person registered for vaccination
--    name and address are composite attributes (stored as their parts)
--    age is a derived attribute (computed from dob, never stored)
-- ---------------------------------------------------------------------
CREATE TABLE Citizen (
    citizen_id     INT          AUTO_INCREMENT PRIMARY KEY,
    aadhaar_no     CHAR(12)     NOT NULL UNIQUE,
    first_name     VARCHAR(40)  NOT NULL,
    last_name      VARCHAR(40),
    dob            DATE         NOT NULL,
    gender         CHAR(1)      NOT NULL,
    street         VARCHAR(100),
    city           VARCHAR(40)  NOT NULL,
    pincode        CHAR(6)      NOT NULL,
    registered_on  DATE         NOT NULL DEFAULT (CURRENT_DATE),
    CONSTRAINT chk_citizen_gender  CHECK (gender IN ('M', 'F', 'O')),
    CONSTRAINT chk_citizen_aadhaar CHECK (aadhaar_no REGEXP '^[0-9]{12}$'),
    CONSTRAINT chk_citizen_pincode CHECK (pincode REGEXP '^[0-9]{6}$'),
    CONSTRAINT chk_citizen_dob     CHECK (dob <= registered_on)
);

-- ---------------------------------------------------------------------
-- 2. CITIZEN_PHONE : multivalued attribute "phone" of Citizen
-- ---------------------------------------------------------------------
CREATE TABLE Citizen_Phone (
    citizen_id  INT       NOT NULL,
    phone_no    CHAR(10)  NOT NULL,
    PRIMARY KEY (citizen_id, phone_no),
    CONSTRAINT fk_phone_citizen FOREIGN KEY (citizen_id)
        REFERENCES Citizen(citizen_id) ON DELETE CASCADE,
    CONSTRAINT chk_phone_format CHECK (phone_no REGEXP '^[6-9][0-9]{9}$')
);

-- ---------------------------------------------------------------------
-- 3. VACCINE
-- ---------------------------------------------------------------------
CREATE TABLE Vaccine (
    vaccine_id      INT          AUTO_INCREMENT PRIMARY KEY,
    vaccine_name    VARCHAR(50)  NOT NULL UNIQUE,
    manufacturer    VARCHAR(60)  NOT NULL,
    doses_required  TINYINT      NOT NULL,
    gap_days        SMALLINT     NOT NULL DEFAULT 0,   -- minimum days between consecutive doses
    min_age         TINYINT      NOT NULL DEFAULT 0,   -- minimum age (years) to be eligible
    CONSTRAINT chk_vaccine_doses   CHECK (doses_required BETWEEN 1 AND 5),
    CONSTRAINT chk_vaccine_gap     CHECK (gap_days >= 0),
    CONSTRAINT chk_vaccine_min_age CHECK (min_age >= 0)
);

-- ---------------------------------------------------------------------
-- 4. VACCINATION_CENTRE
-- ---------------------------------------------------------------------
CREATE TABLE Vaccination_Centre (
    centre_id       INT           AUTO_INCREMENT PRIMARY KEY,
    centre_name     VARCHAR(80)   NOT NULL UNIQUE,
    centre_type     VARCHAR(12)   NOT NULL,
    street          VARCHAR(100),
    city            VARCHAR(40)   NOT NULL,
    pincode         CHAR(6)       NOT NULL,
    daily_capacity  INT           NOT NULL,
    CONSTRAINT chk_centre_type     CHECK (centre_type IN ('Government', 'Private')),
    CONSTRAINT chk_centre_capacity CHECK (daily_capacity > 0),
    CONSTRAINT chk_centre_pincode  CHECK (pincode REGEXP '^[0-9]{6}$')
);

-- ---------------------------------------------------------------------
-- 5. HEALTH_WORKER : works at (is posted to) one centre  -> 1:N
-- ---------------------------------------------------------------------
CREATE TABLE Health_Worker (
    worker_id    INT          AUTO_INCREMENT PRIMARY KEY,
    worker_name  VARCHAR(80)  NOT NULL,
    role         VARCHAR(12)  NOT NULL,
    phone_no     CHAR(10)     NOT NULL UNIQUE,
    centre_id    INT          NOT NULL,
    joined_on    DATE         NOT NULL,
    CONSTRAINT fk_worker_centre FOREIGN KEY (centre_id)
        REFERENCES Vaccination_Centre(centre_id),
    CONSTRAINT chk_worker_role  CHECK (role IN ('Doctor', 'Nurse', 'Vaccinator')),
    CONSTRAINT chk_worker_phone CHECK (phone_no REGEXP '^[6-9][0-9]{9}$')
);

-- ---------------------------------------------------------------------
-- 6. DRIVE : a vaccination campaign running between two dates
-- ---------------------------------------------------------------------
CREATE TABLE Drive (
    drive_id      INT          AUTO_INCREMENT PRIMARY KEY,
    drive_name    VARCHAR(80)  NOT NULL UNIQUE,
    start_date    DATE         NOT NULL,
    end_date      DATE         NOT NULL,
    target_group  VARCHAR(80),
    CONSTRAINT chk_drive_dates CHECK (end_date >= start_date)
);

-- ---------------------------------------------------------------------
-- 7. SLOT : WEAK ENTITY, identified by its owner Vaccination_Centre
--    partial key = (slot_date, slot_time)
-- ---------------------------------------------------------------------
CREATE TABLE Slot (
    centre_id     INT   NOT NULL,
    slot_date     DATE  NOT NULL,
    slot_time     TIME  NOT NULL,
    vaccine_id    INT   NOT NULL,
    drive_id      INT,
    capacity      INT   NOT NULL,
    booked_count  INT   NOT NULL DEFAULT 0,          -- maintained by triggers
    PRIMARY KEY (centre_id, slot_date, slot_time),
    CONSTRAINT fk_slot_centre  FOREIGN KEY (centre_id)
        REFERENCES Vaccination_Centre(centre_id) ON DELETE CASCADE,
    CONSTRAINT fk_slot_vaccine FOREIGN KEY (vaccine_id) REFERENCES Vaccine(vaccine_id),
    CONSTRAINT fk_slot_drive   FOREIGN KEY (drive_id)   REFERENCES Drive(drive_id),
    CONSTRAINT chk_slot_capacity CHECK (capacity > 0),
    CONSTRAINT chk_slot_booked   CHECK (booked_count BETWEEN 0 AND capacity)
);

-- ---------------------------------------------------------------------
-- 8. APPOINTMENT : a citizen books a slot
-- ---------------------------------------------------------------------
CREATE TABLE Appointment (
    appt_id      INT          AUTO_INCREMENT PRIMARY KEY,
    citizen_id   INT          NOT NULL,
    centre_id    INT          NOT NULL,
    slot_date    DATE         NOT NULL,
    slot_time    TIME         NOT NULL,
    dose_number  TINYINT      NOT NULL,
    status       VARCHAR(10)  NOT NULL DEFAULT 'Booked',
    booked_on    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_appt_citizen FOREIGN KEY (citizen_id) REFERENCES Citizen(citizen_id),
    CONSTRAINT fk_appt_slot    FOREIGN KEY (centre_id, slot_date, slot_time)
        REFERENCES Slot(centre_id, slot_date, slot_time),
    CONSTRAINT uq_appt_citizen_slot UNIQUE (citizen_id, centre_id, slot_date, slot_time),
    CONSTRAINT chk_appt_status CHECK (status IN ('Booked', 'Completed', 'No-show', 'Cancelled')),
    CONSTRAINT chk_appt_dose   CHECK (dose_number >= 1)
);

-- ---------------------------------------------------------------------
-- 9. CENTRE_STOCK : M:N between Vaccination_Centre and Vaccine
--    (one row per batch received at a centre)
-- ---------------------------------------------------------------------
CREATE TABLE Centre_Stock (
    centre_id    INT          NOT NULL,
    vaccine_id   INT          NOT NULL,
    batch_no     VARCHAR(20)  NOT NULL,
    quantity     INT          NOT NULL,                -- doses left, reduced by trigger
    received_on  DATE         NOT NULL,
    expiry_date  DATE         NOT NULL,
    PRIMARY KEY (centre_id, vaccine_id, batch_no),
    CONSTRAINT fk_stock_centre  FOREIGN KEY (centre_id)  REFERENCES Vaccination_Centre(centre_id),
    CONSTRAINT fk_stock_vaccine FOREIGN KEY (vaccine_id) REFERENCES Vaccine(vaccine_id),
    CONSTRAINT chk_stock_qty    CHECK (quantity >= 0),
    CONSTRAINT chk_stock_dates  CHECK (expiry_date > received_on)
);

-- ---------------------------------------------------------------------
-- 10. DOSE_RECORD : M:N "receives" between Citizen and Vaccine,
--     administered by a Health_Worker at a centre from a stock batch
-- ---------------------------------------------------------------------
CREATE TABLE Dose_Record (
    record_id    INT          AUTO_INCREMENT PRIMARY KEY,
    citizen_id   INT          NOT NULL,
    vaccine_id   INT          NOT NULL,
    dose_number  TINYINT      NOT NULL,
    centre_id    INT          NOT NULL,
    batch_no     VARCHAR(20)  NOT NULL,
    worker_id    INT          NOT NULL,
    appt_id      INT          UNIQUE,                  -- NULL for walk-ins
    date_given   DATE         NOT NULL,
    CONSTRAINT fk_dose_citizen FOREIGN KEY (citizen_id) REFERENCES Citizen(citizen_id),
    CONSTRAINT fk_dose_vaccine FOREIGN KEY (vaccine_id) REFERENCES Vaccine(vaccine_id),
    CONSTRAINT fk_dose_batch   FOREIGN KEY (centre_id, vaccine_id, batch_no)
        REFERENCES Centre_Stock(centre_id, vaccine_id, batch_no),
    CONSTRAINT fk_dose_worker  FOREIGN KEY (worker_id) REFERENCES Health_Worker(worker_id),
    CONSTRAINT fk_dose_appt    FOREIGN KEY (appt_id)   REFERENCES Appointment(appt_id),
    CONSTRAINT uq_dose_once    UNIQUE (citizen_id, vaccine_id, dose_number),
    CONSTRAINT chk_dose_number CHECK (dose_number >= 1)
);

-- ---------------------------------------------------------------------
-- 11. ADVERSE_EVENT : side effects reported after a dose
--     (AEFI = Adverse Event Following Immunization)
-- ---------------------------------------------------------------------
CREATE TABLE Adverse_Event (
    event_id     INT           AUTO_INCREMENT PRIMARY KEY,
    record_id    INT           NOT NULL,
    symptoms     VARCHAR(200)  NOT NULL,
    severity     VARCHAR(10)   NOT NULL,
    hospitalised BOOLEAN       NOT NULL DEFAULT FALSE,
    reported_on  DATE          NOT NULL,
    CONSTRAINT fk_event_dose FOREIGN KEY (record_id)
        REFERENCES Dose_Record(record_id) ON DELETE CASCADE,
    CONSTRAINT chk_event_severity CHECK (severity IN ('Mild', 'Moderate', 'Severe'))
);

-- Indexes for the columns the analysis queries filter and group on
CREATE INDEX idx_dose_date   ON Dose_Record(date_given);
CREATE INDEX idx_appt_status ON Appointment(status);
CREATE INDEX idx_citizen_city ON Citizen(city);


-- =====================================================================
--  TRIGGERS
-- =====================================================================
DELIMITER $$

-- T1. Before booking: reject if the slot is full or the citizen is under age
CREATE TRIGGER trg_appointment_before_insert
BEFORE INSERT ON Appointment
FOR EACH ROW
BEGIN
    DECLARE v_capacity INT;
    DECLARE v_booked   INT;
    DECLARE v_min_age  INT;
    DECLARE v_age      INT;

    SET v_capacity = (SELECT capacity FROM Slot
                      WHERE centre_id = NEW.centre_id AND slot_date = NEW.slot_date
                        AND slot_time = NEW.slot_time);
    SET v_booked   = (SELECT booked_count FROM Slot
                      WHERE centre_id = NEW.centre_id AND slot_date = NEW.slot_date
                        AND slot_time = NEW.slot_time);
    SET v_min_age  = (SELECT v.min_age FROM Slot s JOIN Vaccine v ON v.vaccine_id = s.vaccine_id
                      WHERE s.centre_id = NEW.centre_id AND s.slot_date = NEW.slot_date
                        AND s.slot_time = NEW.slot_time);
    SET v_age      = (SELECT TIMESTAMPDIFF(YEAR, dob, NEW.slot_date)
                      FROM Citizen WHERE citizen_id = NEW.citizen_id);

    IF NEW.status <> 'Cancelled' AND v_booked >= v_capacity THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Booking failed: this slot is already full';
    END IF;

    IF v_age < v_min_age THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Booking failed: citizen is below the minimum age for this vaccine';
    END IF;
END$$

-- T2. After booking: increase the slot's booked_count
CREATE TRIGGER trg_appointment_after_insert
AFTER INSERT ON Appointment
FOR EACH ROW
BEGIN
    IF NEW.status <> 'Cancelled' THEN
        UPDATE Slot SET booked_count = booked_count + 1
        WHERE centre_id = NEW.centre_id AND slot_date = NEW.slot_date AND slot_time = NEW.slot_time;
    END IF;
END$$

-- T3. When an appointment is cancelled, free the seat (and re-take it if un-cancelled)
CREATE TRIGGER trg_appointment_after_update
AFTER UPDATE ON Appointment
FOR EACH ROW
BEGIN
    IF OLD.status <> 'Cancelled' AND NEW.status = 'Cancelled' THEN
        UPDATE Slot SET booked_count = booked_count - 1
        WHERE centre_id = NEW.centre_id AND slot_date = NEW.slot_date AND slot_time = NEW.slot_time;
    ELSEIF OLD.status = 'Cancelled' AND NEW.status <> 'Cancelled' THEN
        UPDATE Slot SET booked_count = booked_count + 1
        WHERE centre_id = NEW.centre_id AND slot_date = NEW.slot_date AND slot_time = NEW.slot_time;
    END IF;
END$$

-- T4. Before recording a dose: enforce the vaccination rules
--     * dose number must not exceed doses_required
--     * the previous dose must exist and the minimum gap must have passed
--     * the batch must have stock, be received and not be expired
--     * if linked to an appointment, it must be the same centre and vaccine
CREATE TRIGGER trg_dose_before_insert
BEFORE INSERT ON Dose_Record
FOR EACH ROW
BEGIN
    DECLARE v_required  INT;
    DECLARE v_gap       INT;
    DECLARE v_prev_date DATE;
    DECLARE v_qty       INT;
    DECLARE v_expiry    DATE;
    DECLARE v_received  DATE;
    DECLARE v_slot_vacc INT;
    DECLARE v_appt_ctr  INT;

    SET v_required = (SELECT doses_required FROM Vaccine WHERE vaccine_id = NEW.vaccine_id);
    SET v_gap      = (SELECT gap_days       FROM Vaccine WHERE vaccine_id = NEW.vaccine_id);

    IF NEW.dose_number > v_required THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Dose number exceeds the doses required for this vaccine';
    END IF;

    IF NEW.dose_number > 1 THEN
        SET v_prev_date = (SELECT date_given FROM Dose_Record
                           WHERE citizen_id = NEW.citizen_id AND vaccine_id = NEW.vaccine_id
                             AND dose_number = NEW.dose_number - 1);
        IF v_prev_date IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Previous dose has not been recorded';
        END IF;
        IF DATEDIFF(NEW.date_given, v_prev_date) < v_gap THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Minimum gap between doses has not been completed';
        END IF;
    END IF;

    SELECT quantity, expiry_date, received_on INTO v_qty, v_expiry, v_received
    FROM Centre_Stock
    WHERE centre_id = NEW.centre_id AND vaccine_id = NEW.vaccine_id AND batch_no = NEW.batch_no;

    IF v_qty IS NULL OR v_qty <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Out of stock: no doses left in this batch';
    END IF;
    IF NEW.date_given > v_expiry THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This batch has expired';
    END IF;
    IF NEW.date_given < v_received THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'This batch had not been received on that date';
    END IF;

    IF NEW.appt_id IS NOT NULL THEN
        SELECT s.vaccine_id, s.centre_id INTO v_slot_vacc, v_appt_ctr
        FROM Appointment a
        JOIN Slot s ON s.centre_id = a.centre_id AND s.slot_date = a.slot_date
                   AND s.slot_time = a.slot_time
        WHERE a.appt_id = NEW.appt_id;
        IF v_slot_vacc <> NEW.vaccine_id OR v_appt_ctr <> NEW.centre_id THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Dose does not match the appointment''s centre / vaccine';
        END IF;
    END IF;
END$$

-- T5. After recording a dose: reduce stock and mark the appointment completed
CREATE TRIGGER trg_dose_after_insert
AFTER INSERT ON Dose_Record
FOR EACH ROW
BEGIN
    UPDATE Centre_Stock SET quantity = quantity - 1
    WHERE centre_id = NEW.centre_id AND vaccine_id = NEW.vaccine_id AND batch_no = NEW.batch_no;

    IF NEW.appt_id IS NOT NULL THEN
        UPDATE Appointment SET status = 'Completed' WHERE appt_id = NEW.appt_id;
    END IF;
END$$


-- =====================================================================
--  STORED PROCEDURE : check whether a citizen is eligible for a vaccine
--  Usage: CALL check_eligibility(5, 1);
-- =====================================================================
CREATE PROCEDURE check_eligibility(IN p_citizen INT, IN p_vaccine INT)
BEGIN
    DECLARE v_age      INT;
    DECLARE v_min_age  INT;
    DECLARE v_required INT;
    DECLARE v_gap      INT;
    DECLARE v_taken    INT;
    DECLARE v_last     DATE;
    DECLARE v_due      DATE;
    DECLARE v_msg      VARCHAR(200);

    SET v_age      = (SELECT TIMESTAMPDIFF(YEAR, dob, CURDATE()) FROM Citizen WHERE citizen_id = p_citizen);
    SET v_min_age  = (SELECT min_age        FROM Vaccine WHERE vaccine_id = p_vaccine);
    SET v_required = (SELECT doses_required FROM Vaccine WHERE vaccine_id = p_vaccine);
    SET v_gap      = (SELECT gap_days       FROM Vaccine WHERE vaccine_id = p_vaccine);
    SET v_taken    = (SELECT COUNT(*)        FROM Dose_Record WHERE citizen_id = p_citizen AND vaccine_id = p_vaccine);
    SET v_last     = (SELECT MAX(date_given) FROM Dose_Record WHERE citizen_id = p_citizen AND vaccine_id = p_vaccine);

    IF v_age IS NULL THEN
        SET v_msg = 'Citizen not found';
    ELSEIF v_min_age IS NULL THEN
        SET v_msg = 'Vaccine not found';
    ELSEIF v_age < v_min_age THEN
        SET v_msg = CONCAT('Not eligible: minimum age is ', v_min_age, ' years');
    ELSEIF v_taken >= v_required THEN
        SET v_msg = 'Fully vaccinated';
    ELSEIF v_taken = 0 THEN
        SET v_due = CURDATE();
        SET v_msg = 'Eligible for dose 1';
    ELSE
        SET v_due = DATE_ADD(v_last, INTERVAL v_gap DAY);
        IF v_due <= CURDATE() THEN
            SET v_msg = CONCAT('Eligible for dose ', v_taken + 1);
        ELSE
            SET v_msg = CONCAT('Dose ', v_taken + 1, ' due on ', DATE_FORMAT(v_due, '%d-%b-%Y'));
        END IF;
    END IF;

    SELECT p_citizen  AS citizen_id,
           p_vaccine  AS vaccine_id,
           v_taken    AS doses_taken,
           v_required AS doses_required,
           v_due      AS next_due_on,
           v_msg      AS status;
END$$

DELIMITER ;


-- =====================================================================
--  VIEWS
-- =====================================================================

-- V1. Citizen with the derived attribute "age" and an age group
CREATE VIEW citizen_details AS
SELECT c.citizen_id,
       CONCAT(c.first_name, ' ', IFNULL(c.last_name, '')) AS full_name,
       c.gender,
       c.dob,
       TIMESTAMPDIFF(YEAR, c.dob, CURDATE()) AS age,
       CASE
           WHEN TIMESTAMPDIFF(YEAR, c.dob, CURDATE()) < 18 THEN '0-17'
           WHEN TIMESTAMPDIFF(YEAR, c.dob, CURDATE()) < 45 THEN '18-44'
           WHEN TIMESTAMPDIFF(YEAR, c.dob, CURDATE()) < 60 THEN '45-59'
           ELSE '60+'
       END AS age_group,
       c.city,
       c.registered_on
FROM Citizen c;

-- V2. Citizens who have completed every dose of a vaccine
CREATE VIEW fully_vaccinated_citizens AS
SELECT c.citizen_id,
       CONCAT(c.first_name, ' ', IFNULL(c.last_name, '')) AS full_name,
       c.city,
       v.vaccine_name,
       COUNT(*)          AS doses_taken,
       MAX(d.date_given) AS completed_on
FROM Dose_Record d
JOIN Citizen c ON c.citizen_id = d.citizen_id
JOIN Vaccine v ON v.vaccine_id = d.vaccine_id
GROUP BY c.citizen_id, c.first_name, c.last_name, c.city,
         v.vaccine_id, v.vaccine_name, v.doses_required
HAVING COUNT(*) = v.doses_required;

-- V3. Citizens part-way through a course, with the date the next dose is due
CREATE VIEW next_dose_due AS
SELECT c.citizen_id,
       CONCAT(c.first_name, ' ', IFNULL(c.last_name, '')) AS full_name,
       c.city,
       v.vaccine_id,
       v.vaccine_name,
       COUNT(*)          AS doses_taken,
       v.doses_required,
       MAX(d.date_given) AS last_dose_on,
       DATE_ADD(MAX(d.date_given), INTERVAL v.gap_days DAY) AS next_due_on
FROM Dose_Record d
JOIN Citizen c ON c.citizen_id = d.citizen_id
JOIN Vaccine v ON v.vaccine_id = d.vaccine_id
GROUP BY c.citizen_id, c.first_name, c.last_name, c.city,
         v.vaccine_id, v.vaccine_name, v.doses_required, v.gap_days
HAVING COUNT(*) < v.doses_required;

-- V4. Daily summary of each centre's activity
CREATE VIEW centre_daily_summary AS
SELECT vc.centre_id,
       vc.centre_name,
       d.date_given,
       COUNT(*)                     AS doses_given,
       COUNT(DISTINCT d.citizen_id) AS citizens_served,
       vc.daily_capacity,
       ROUND(100 * COUNT(*) / vc.daily_capacity, 1) AS capacity_used_pct
FROM Dose_Record d
JOIN Vaccination_Centre vc ON vc.centre_id = d.centre_id
GROUP BY vc.centre_id, vc.centre_name, d.date_given, vc.daily_capacity;
