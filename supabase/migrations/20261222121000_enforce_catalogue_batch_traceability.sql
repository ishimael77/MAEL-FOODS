-- Physical goods in MAEL FOODS must retain batch/lot traceability.
ALTER TABLE catalog.products
  ADD CONSTRAINT products_physical_lot_tracking_ck
  CHECK (product_type <> 'PHYSICAL' OR requires_lot_tracking = true);
