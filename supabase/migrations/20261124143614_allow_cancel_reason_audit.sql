ALTER TABLE public.staff_order_actions
  DROP CONSTRAINT IF EXISTS staff_order_actions_action_type_check;

ALTER TABLE public.staff_order_actions
  ADD CONSTRAINT staff_order_actions_action_type_check
  CHECK (
    action_type IN ('confirmed', 'cancelled', 'call_later', 'edited')
    OR (
      action_type LIKE 'cancelled:%'
      AND char_length(substring(action_type FROM 11)) BETWEEN 1 AND 180
    )
  );