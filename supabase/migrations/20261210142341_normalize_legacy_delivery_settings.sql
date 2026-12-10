-- Remove the retired Agadir-only fee and obsolete free-delivery threshold message.
UPDATE public.site_settings
SET agadir_delivery_fee = 10,
    announcement_text = CASE
      WHEN lower(trim(coalesce(announcement_text,''))) IN (
        'free delivery on orders of 160 dh or more',
        'free delivery on orders over 160 dh'
      ) THEN 'Cash on delivery in Morocco'
      ELSE announcement_text
    END
WHERE id = true;

ALTER TABLE public.site_settings
  ALTER COLUMN agadir_delivery_fee SET DEFAULT 10;
