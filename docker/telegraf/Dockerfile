FROM telegraf:1.29

COPY config/telegraf.conf /etc/telegraf/telegraf.conf
COPY config/sensors.conf /etc/telegraf/telegraf.d/sensors.conf

RUN chmod 644 /etc/telegraf/telegraf.conf /etc/telegraf/telegraf.d/sensors.conf

USER telegraf

CMD ["telegraf", "--config", "/etc/telegraf/telegraf.conf", "--config-directory", "/etc/telegraf/telegraf.d"]
