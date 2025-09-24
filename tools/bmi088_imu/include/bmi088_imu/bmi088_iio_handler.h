#ifndef BMI088_IIO_HANDLER_H
#define BMI088_IIO_HANDLER_H

#include "bmi088_iio_define.h"
#include <array>
#include <stdio.h>
#include <unordered_map>

namespace bmi088_imu
{

    class Bmi088IioHandler
    {
    public:
        Bmi088IioHandler();
        ~Bmi088IioHandler();

        Imu GetImu();

    private:
        int SetupIIO();
        int ReadRaw(const std::string raw);
        int WriteSysfsInt(const SensorType sensor_type, const std::string &attr, const int value);
        int ReadSysfsInt(const SensorType sensor_type, const std::string &attr, int &value);
        int WriteSysfsDouble(const SensorType sensor_type, const std::string &attr, const double value);
        int ReadSysfsDouble(const SensorType sensor_type, const std::string &attr, double &value);
        int GetSensorOrient(const SensorType sensor_type);
        int SetSensorSamplingFreq(const SensorType sensor_type, const int sampling_freq);
        int GetSensorSamplingFreq(const SensorType sensor_type, int &sampling_freq);
        int SetSensorScale(const SensorType sensor_type, const int scale);

    private:
           std::unordered_map<std::string, FILE *> m_fds;
        std::array<int, 9> m_accl_orient;
        double m_accel_scale = 0.0;
        double m_anglvel_scale = 0.0;
        double m_temp_scale = 0.0;
        double m_temp_offset = 0.0;
    };
}

#endif