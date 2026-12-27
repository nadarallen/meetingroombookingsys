import { Type } from 'typebox';

export const PutSettingsBodySchema = Type.Object(
  {
    businessStartHour: Type.Integer({ minimum: 0, maximum: 23 }),
    businessEndHour: Type.Integer({ minimum: 1, maximum: 24 }),
    maxBookingMinutes: Type.Integer({ minimum: 15, maximum: 1440 }),
    bookingHorizonDays: Type.Integer({ minimum: 1, maximum: 365 }),
    confirmationMode: Type.Union([
      Type.Literal('auto_confirm_checkin'),
      Type.Literal('approval'),
      Type.Literal('auto_confirm_only'),
    ]),
    checkInWindowMinutes: Type.Integer({ minimum: 0, maximum: 240 }),
    reminderMinutesBefore: Type.Integer({ minimum: 0, maximum: 1440 }),
    siteUtcOffsetMinutes: Type.Integer({ minimum: -720, maximum: 840 }),
  },
  { additionalProperties: false },
);
