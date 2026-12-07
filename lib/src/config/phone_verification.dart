const readOnlyPhoneVerification = bool.fromEnvironment(
  'ORGANESSONIUM_DISCORD_READ_ONLY',
);

const phoneUploadVerification =
    readOnlyPhoneVerification &&
    bool.fromEnvironment('ORGANESSONIUM_VERIFY_REAL_UPLOADS');
