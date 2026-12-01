# Reflection в MainActivity для pre-grant MediaProjection:
# достаём private-поля flutter_webrtc. Без keep R8 переименует их.
-keep class com.cloudwebrtc.webrtc.FlutterWebRTCPlugin { *; }
-keep class com.cloudwebrtc.webrtc.MethodCallHandlerImpl { *; }
-keep class com.cloudwebrtc.webrtc.GetUserMediaImpl { *; }
