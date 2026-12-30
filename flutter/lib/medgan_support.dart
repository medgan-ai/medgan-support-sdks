/// The MedGAN Support chat for Flutter apps.
library;

export 'src/core.dart'
    show
        sdkVersion,
        SupportConfigurationError,
        SupportConfigurationProblem,
        SupportEvent,
        SupportEventType,
        SupportLanguage;
export 'src/support_chat.dart' show AnonymousIdStore, SupportChat, SupportChatController;
