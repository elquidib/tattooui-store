ALTER TABLE public.products
    ADD COLUMN IF NOT EXISTS variants jsonb NOT NULL DEFAULT '[]'::jsonb;
  ALTER TABLE public.order_items
    ADD COLUMN IF NOT EXISTS variant_id text,
    ADD COLUMN IF NOT EXISTS variant_name text,
    ADD COLUMN IF NOT EXISTS variant_image_url text;