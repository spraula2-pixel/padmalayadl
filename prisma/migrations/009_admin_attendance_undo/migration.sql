BEGIN;
CREATE OR REPLACE FUNCTION check_entry() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
 instant timestamptz := clock_timestamp();
 today text := (instant AT TIME ZONE 'Asia/Kolkata')::date::text;
 r record;
 is_admin boolean := TG_OP='UPDATE'
  AND EXISTS (SELECT 1 FROM "Admin" WHERE id=current_setting('padmalaya.marking_admin',true));
 admin_mark boolean := is_admin AND NEW.status='Present';
 admin_undo boolean := is_admin AND OLD.status='Present' AND NEW.status IN ('Pending','Absent');
BEGIN
 IF TG_OP='DELETE' OR (TG_OP='UPDATE' AND OLD.status <> 'Pending' AND NOT (admin_mark AND OLD.status='Absent') AND NOT admin_undo) THEN RAISE EXCEPTION 'Locked'; END IF;
 SELECT a.status, e.status AS course_status,s."phoneNumber" INTO STRICT r
 FROM "SlotReservation" a JOIN "Enrollment" e ON e.id=a."enrollmentId"
 JOIN "Student" s ON s.id=e."studentId"
 WHERE a.id=NEW."reservationId" AND a."scheduledDate"=NEW."scheduledDate" AND a."enrollmentId"=NEW."enrollmentId";
 IF NEW."entryTimestamp" IS NOT NULL THEN RAISE EXCEPTION 'Automatic time only'; END IF;
 IF admin_undo THEN
  IF r.status NOT IN ('Reserved','Makeup') OR r.course_status <> 'Active' THEN RAISE EXCEPTION 'Inactive session'; END IF;
  IF EXISTS (SELECT 1 FROM "Bill" WHERE "enrollmentId"=NEW."enrollmentId") THEN RAISE EXCEPTION 'Bill already issued'; END IF;
  IF NEW.status='Absent' AND NEW."scheduledDate">=today THEN RAISE EXCEPTION 'Too early'; END IF;
  IF NEW.status='Pending' AND NEW."scheduledDate"<today THEN RAISE EXCEPTION 'Past session'; END IF;
  NEW."dailyPhone":=NULL;
  NEW."entryTimestamp":=NULL;
  RETURN NEW;
 END IF;
 IF NEW.status='Present' THEN
  IF admin_mark THEN
   IF r.status NOT IN ('Reserved','Makeup') OR r.course_status <> 'Active' THEN RAISE EXCEPTION 'Inactive session'; END IF;
   -- Only student self-checks participate in the daily phone uniqueness constraint.
   NEW."dailyPhone":=NULL;
   NEW."entryTimestamp":=instant;
   RETURN NEW;
  END IF;
  IF r.status NOT IN ('Reserved','Makeup') OR r.course_status<>'Active' OR NEW."scheduledDate"<today OR EXISTS (
   SELECT 1 FROM "Attendance" a WHERE a."enrollmentId"=NEW."enrollmentId"
   AND a.status='Pending' AND a."dayNumber"<NEW."dayNumber"
  ) THEN RAISE EXCEPTION 'Only next pending session allowed'; END IF;
  NEW."dailyPhone":=r."phoneNumber";
  NEW."entryTimestamp":=instant;
 ELSIF NEW.status='Absent' AND NEW."scheduledDate">=today THEN RAISE EXCEPTION 'Too early';
 END IF;
 RETURN NEW;
END $$;
COMMIT;
