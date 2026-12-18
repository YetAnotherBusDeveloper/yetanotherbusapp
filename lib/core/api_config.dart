class ApiConfig {
  ApiConfig._();

  static const baseUrl = String.fromEnvironment(
    'YABUS_API_BASE_URL',
    defaultValue: 'https://bus.avianjay.sbs',
  );

  static const webAuthRedirectUri = String.fromEnvironment(
    'YABUS_WEB_AUTH_REDIRECT_URI',
    defaultValue: 'https://busapp.avianjay.sbs/app/',
  );

  static const appAuthRedirectUri = String.fromEnvironment(
    'YABUS_APP_AUTH_REDIRECT_URI',
    defaultValue: 'yabus://auth-callback',
  );

  static const defaultGoogleWebClientId =
      '1011547280811-0a0vj5f6r537ps0dfacp70cnectqo7cq.apps.googleusercontent.com';

  static const defaultGoogleIosClientId =
      '1011547280811-qsc8ih9vjpfmfm94e9pu1bq54tjpak1i.apps.googleusercontent.com';

  static const googleWebClientId = String.fromEnvironment(
    'YABUS_GOOGLE_WEB_CLIENT_ID',
    defaultValue: '',
  );

  static const googleIosClientId = String.fromEnvironment(
    'YABUS_GOOGLE_IOS_CLIENT_ID',
    defaultValue: '',
  );
}
