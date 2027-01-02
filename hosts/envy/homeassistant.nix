{ ... }:

{
  # Native Home Assistant (no supervisor, no add-on store). Integrations whose
  # Python dependencies are not bundled need an entry in
  # `services.home-assistant.extraComponents`; anything that would be an add-on
  # upstream (Mosquitto, Zigbee2MQTT, ESPHome, Matter) is its own NixOS unit.
  #
  # `default_config` is the standard UI stack (frontend, history, logbook,
  # automation/script/scene, mobile_app, zeroconf discovery). Location, units
  # and the owner account are set during onboarding and live in
  # /var/lib/hass/.storage, which the restic /var/lib backup covers.
  services.home-assistant = {
    enable = true;
    extraComponents = [
      "default_config"
      "met"
      "esphome"
      # Integrations used from the UI. A missing component makes the UI say
      # "Config flow could not be loaded: Invalid handler specified".
      "hue"
      "adguard"
      "google"
      "google_assistant"
      "google_generative_ai_conversation"
      "google_translate"
      "home_connect"
    ];
    config = {
      default_config = { };
      homeassistant = {
        name = "Home";
        unit_system = "metric";
        external_url = "https://homeassistant.home";
        internal_url = "https://homeassistant.home";
      };
      # Caddy on this host terminates TLS for homeassistant.home.
      http = {
        use_x_forwarded_for = true;
        trusted_proxies = [ "127.0.0.1" "::1" ];
      };
    };
  };

  networking.firewall.allowedTCPPorts = [ 8123 ];
}
