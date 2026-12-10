--run this after running seed_demo.sql to simulate the process of obtaining a delivery order for shipment R-13487

BEGIN;

SELECT set_config('mccms.employee_id', '1', true);

UPDATE container
   SET gate_out_date = CURRENT_DATE - INTERVAL '2 days'
 WHERE container_no = 'MSKU8901234'
   AND shipment_id = (SELECT shipment_id FROM shipment WHERE job_no = 'R-13487');

UPDATE shipment
   SET status = 'Customs Cleared'
 WHERE job_no = 'R-13487' AND status = 'GD Filed';

INSERT INTO document_header (
  doc_type, doc_family, doc_no, series_code, doc_date, due_date,
  shipment_id, party_id, branch_id, currency_code, exchange_rate, status, remarks
)
SELECT
  'PURCHASE_DELIVERY_ORDER', 'PURCHASE', 'PDO-2026-0002', 'PDO-2026',
  CURRENT_DATE - INTERVAL '1 day', CURRENT_DATE + INTERVAL '5 days',
  s.shipment_id,
  (SELECT party_id FROM party WHERE party_name = 'Maersk Line Pakistan'),
  s.branch_id, 'PKR', 1.0000, 'Submitted', 'Delivery order received for R-13487'
FROM shipment s
WHERE s.job_no = 'R-13487'
ON CONFLICT (doc_no) DO NOTHING;

INSERT INTO purchase_delivery_order (doc_id, doc_type, do_number, issued_on, received_on)
SELECT h.doc_id, 'PURCHASE_DELIVERY_ORDER', 'DO-MAEU-77411',
       CURRENT_DATE - INTERVAL '1 day', CURRENT_DATE
FROM document_header h
WHERE h.doc_no = 'PDO-2026-0002'
ON CONFLICT (doc_id) DO NOTHING;

UPDATE shipment
   SET status = 'DO Obtained'
 WHERE job_no = 'R-13487' AND status = 'Customs Cleared';

UPDATE shipment
   SET status = 'Arrived at Destination'
 WHERE job_no = 'R-13487' AND status = 'DO Obtained';

COMMIT;