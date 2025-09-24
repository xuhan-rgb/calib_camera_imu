#include "bmi088_iio_handler.h"

#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <inttypes.h>
#include <math.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include <chrono>
#include <ctime>
#include <iomanip>  // 必须包含此头文件
#include <iostream>
#include <vector>

namespace bmi088_imu
{
Bmi088IioHandler::Bmi088IioHandler() : m_accl_orient{{0, 0, 0, 0, 0, 0, 0, 0, 0}}
{
    if (int ret = SetupIIO(); ret != 0)
    {
        printf("failed to set up iio\n");
        fflush(stdout);
    }
}

Bmi088IioHandler::~Bmi088IioHandler()
{
    for (auto&& fd : m_fds)
    {
        fclose(fd.second);
    }
}
Imu Bmi088IioHandler::GetImu()
{
    Imu imu;

    int raw_accel_x   = ReadRaw(SYSFS_IN_ACCEL_X_RAW);
    int raw_accel_y   = ReadRaw(SYSFS_IN_ACCEL_Y_RAW);
    int raw_accel_z   = ReadRaw(SYSFS_IN_ACCEL_Z_RAW);
    int raw_anglvel_x = ReadRaw(SYSFS_IN_ANGLVEL_X_RAW);
    int raw_anglvel_y = ReadRaw(SYSFS_IN_ANGLVEL_Y_RAW);
    int raw_anglvel_z = ReadRaw(SYSFS_IN_ANGLVEL_Z_RAW);
    int raw_temp      = ReadRaw(SYSFS_IN_TEMP_RAW);

    // printf("raw_accel_x: %d, raw_accel_y: %d, raw_accel_z: %d, raw_anglvel_x: %d, raw_anglvel_y: %d, raw_anglvel_z:
    // %d, raw_temp: %d\n", raw_accel_x, raw_accel_y, raw_accel_z, raw_anglvel_x, raw_anglvel_y, raw_anglvel_z,
    // raw_temp);
    imu.accl[0] = raw_accel_x * m_accel_scale;
    imu.accl[1] = raw_accel_y * m_accel_scale;
    imu.accl[2] = raw_accel_z * m_accel_scale;
    // * 取相反数
    imu.accl[0] = -imu.accl[0];
    imu.accl[1] = -imu.accl[1];
    imu.accl[2] = -imu.accl[2];

    imu.anglvel[0] = raw_anglvel_x * m_anglvel_scale;
    imu.anglvel[1] = raw_anglvel_y * m_anglvel_scale;
    imu.anglvel[2] = raw_anglvel_z * m_anglvel_scale;

    imu.temp = (raw_temp + m_temp_offset) * m_temp_scale;
    // 获取时间

    auto                                 now            = std::chrono::system_clock::now();
    static std::chrono::duration<double> last_timestamp = now.time_since_epoch();

    // 强制固定小数格式 + 保留6位小数（避免科学计数法）
    // std::cout << std::fixed << std::setprecision(9);
    // std::cout << "Unix 时间戳: " << timestamp.count() << std::endl;
    auto timestamp = std::chrono::duration_cast<std::chrono::microseconds>(now.time_since_epoch() - last_timestamp);
    if (timestamp.count() > 1e5)
    {
        printf("accl_x: %f, accl_y: %f, accl_z: %f, anglvel_x: %f, anglvel_y: %f, anglvel_z: %f, temp: %f\n",
               imu.accl[0], imu.accl[1], imu.accl[2], imu.anglvel[0], imu.anglvel[1], imu.anglvel[2], imu.temp);
        last_timestamp = now.time_since_epoch();
    }
    return imu;
}
int Bmi088IioHandler::SetupIIO()
{
    // 设置采样频率
    SetSensorSamplingFreq(SensorType::SENSOR_ACCEL, 400);
    SetSensorSamplingFreq(SensorType::SENSOR_GYRO, 400);
    int tempa = 0, tempb = 0;
    GetSensorSamplingFreq(SensorType::SENSOR_ACCEL, tempa);
    GetSensorSamplingFreq(SensorType::SENSOR_GYRO, tempb);
    printf("sampling freq is %d, %d\n", tempa, tempb);

    // 获取scale
    ReadSysfsDouble(SensorType::SENSOR_ACCEL, SYSFS_IN_ACCEL_SCALE, m_accel_scale);
    m_accel_scale = m_accel_scale / 100.0;
    ReadSysfsDouble(SensorType::SENSOR_GYRO, SYSFS_IN_ANGLVEL_SCALE, m_anglvel_scale);
    ReadSysfsDouble(SensorType::SENSOR_ACCEL, SYSFS_IN_TEMP_SCALE, m_temp_scale);
    m_temp_scale = m_temp_scale / 1000.0;
    ReadSysfsDouble(SensorType::SENSOR_ACCEL, SYSFS_IN_TEMP_OFFSET, m_temp_offset);
    printf("scale  is %lf, %lf, %lf, %lf\n", m_accel_scale, m_anglvel_scale, m_temp_scale, m_temp_offset);

    // 获取raw的fds
    std::vector<std::string> gyro_raws{SYSFS_IN_ANGLVEL_X_RAW, SYSFS_IN_ANGLVEL_Y_RAW, SYSFS_IN_ANGLVEL_Z_RAW};
    std::vector<std::string> accel_raws{SYSFS_IN_ACCEL_X_RAW, SYSFS_IN_ACCEL_Y_RAW, SYSFS_IN_ACCEL_Z_RAW,
                                        SYSFS_IN_TEMP_RAW};

    for (auto&& raw : gyro_raws)
    {
        std::string path = SYSFS_PATH + IIO_DEVICE_GYRO + "/" + raw;
        FILE*       fp   = nullptr;
        int         ret  = 0;
        fp               = fopen(path.c_str(), "r");
        if (fp == NULL)
        {
            ret = -errno;
            printf("Failed to open %s\n", path.c_str());
            fflush(stdout);
            return ret;
        }

        m_fds[raw] = std::move(fp);
    }

    for (auto&& raw : accel_raws)
    {
        std::string path = SYSFS_PATH + IIO_DEVICE_ACCEL + "/" + raw;
        FILE*       fp   = nullptr;
        int         ret  = 0;
        fp               = fopen(path.c_str(), "r");
        if (fp == NULL)
        {
            ret = -errno;
            printf("Failed to open %s\n", path.c_str());
            fflush(stdout);
            return ret;
        }

        m_fds[raw] = std::move(fp);
    }

    return 0;
}
int Bmi088IioHandler::ReadRaw(const std::string raw)
{
    FILE* fp    = m_fds[raw];
    int   value = 0;
    if (fscanf(fp, "%d", &value) != 1)
    {
        printf("Failed to read  %s\n", raw.c_str());
    }
    fflush(fp);
    rewind(fp);

    return value;
}
int Bmi088IioHandler::WriteSysfsInt(const SensorType sensor_type, const std::string& attr, const int value)
{
    std::string device_name;
    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        device_name = IIO_DEVICE_ACCEL;
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        device_name = IIO_DEVICE_GYRO;
    }
    else
    {
        printf("invalid sensor type\n");
        fflush(stdout);
        return -1;
    }

    std::string path = SYSFS_PATH + device_name + "/" + attr;

    FILE* fp  = nullptr;
    int   ret = 0;
    fp        = fopen(path.c_str(), "w");
    if (fp == NULL)
    {
        ret = -errno;
        printf("Failed to open %s\n", path.c_str());
    }
    else
    {
        if (fprintf(fp, "%d\n", value) < 0)
        {
            printf("Failed to write to %s\n", path.c_str());
            ret = -errno;
        }
        fclose(fp);
    }
    fflush(stdout);

    return ret;
}
int Bmi088IioHandler::ReadSysfsInt(const SensorType sensor_type, const std::string& attr, int& value)
{
    std::string device_name;
    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        device_name = IIO_DEVICE_ACCEL;
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        device_name = IIO_DEVICE_GYRO;
    }
    else
    {
        printf("invalid sensor type\n");
        fflush(stdout);
        return -1;
    }

    std::string path = SYSFS_PATH + device_name + "/" + attr;

    FILE* fp  = nullptr;
    int   ret = 0;
    fp        = fopen(path.c_str(), "r");
    if (fp == NULL)
    {
        ret = -errno;
        printf("Failed to open %s\n", path.c_str());
    }
    else
    {
        if (fscanf(fp, "%d", &value) != 1)
        {
            printf("Failed to read  %s\n", path.c_str());
            ret = -errno;
        }
        fclose(fp);
    }
    fflush(stdout);

    return ret;
}

int Bmi088IioHandler::WriteSysfsDouble(const SensorType sensor_type, const std::string& attr, const double value)
{
    std::string device_name;
    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        device_name = IIO_DEVICE_ACCEL;
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        device_name = IIO_DEVICE_GYRO;
    }
    else
    {
        printf("invalid sensor type\n");
        fflush(stdout);
        return -1;
    }

    std::string path = SYSFS_PATH + device_name + "/" + attr;

    FILE* fp  = nullptr;
    int   ret = 0;
    fp        = fopen(path.c_str(), "w");
    if (fp == NULL)
    {
        ret = -errno;
        printf("Failed to open %s\n", path.c_str());
    }
    else
    {
        if (fprintf(fp, "%lf\n", value) < 0)
        {
            printf("Failed to write to %s\n", path.c_str());
            ret = -errno;
        }
        fclose(fp);
    }
    fflush(stdout);

    return ret;
}
int Bmi088IioHandler::ReadSysfsDouble(const SensorType sensor_type, const std::string& attr, double& value)
{
    std::string device_name;
    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        device_name = IIO_DEVICE_ACCEL;
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        device_name = IIO_DEVICE_GYRO;
    }
    else
    {
        printf("invalid sensor type\n");
        fflush(stdout);
        return -1;
    }

    std::string path = SYSFS_PATH + device_name + "/" + attr;

    FILE* fp  = nullptr;
    int   ret = 0;
    fp        = fopen(path.c_str(), "r");
    if (fp == NULL)
    {
        ret = -errno;
        printf("Failed to open %s\n", path.c_str());
    }
    else
    {
        if (fscanf(fp, "%lf", &value) != 1)
        {
            printf("Failed to read  %s\n", path.c_str());
            ret = -errno;
        }
        fclose(fp);
    }
    fflush(stdout);

    return ret;
}
int Bmi088IioHandler::GetSensorOrient(const SensorType sensor_type)
{
    std::string device_name;
    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        device_name = IIO_DEVICE_ACCEL;
    }
    else
    {
        printf("invalid sensor type\n");
        fflush(stdout);
        return -1;
    }

    std::string path = SYSFS_PATH + device_name + "/" + SYSFS_IN_MOUNT_MATRIX;

    FILE* fp  = nullptr;
    int   ret = 0;
    fp        = fopen(path.c_str(), "r");
    if (fp == NULL)
    {
        ret = -errno;
        printf("Failed to open %s\n", path.c_str());
    }
    else
    {
        if (sensor_type == SensorType::SENSOR_ACCEL)
        {
            if (fscanf(fp, "%d,%d,%d,%d,%d,%d,%d,%d,%d", &m_accl_orient[0], &m_accl_orient[1], &m_accl_orient[2],
                       &m_accl_orient[3], &m_accl_orient[4], &m_accl_orient[5], &m_accl_orient[6], &m_accl_orient[7],
                       &m_accl_orient[8]) != 9)
            {
                printf("Failed to read  %s\n", path.c_str());
                ret = -errno;
            }
        }

        fclose(fp);
    }
    fflush(stdout);

    return ret;
}

int Bmi088IioHandler::SetSensorSamplingFreq(const SensorType sensor_type, const int sampling_freq)
{
    int ret = 0;

    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        ret = WriteSysfsInt(sensor_type, SYSFS_IN_ACCEL_SAMPLING_FREQUENCY, sampling_freq);
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        ret = WriteSysfsInt(sensor_type, SYSFS_IN_ANGLVEL_SAMPLING_FREQUENCY, sampling_freq);
    }
    else
    {
        printf("invalid sensor type\n");
    }
    fflush(stdout);
    return ret;
}

int Bmi088IioHandler::GetSensorSamplingFreq(const SensorType sensor_type, int& sampling_freq)
{
    int ret = 0;

    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        ret = ReadSysfsInt(sensor_type, SYSFS_IN_ACCEL_SAMPLING_FREQUENCY, sampling_freq);
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        ret = ReadSysfsInt(sensor_type, SYSFS_IN_ANGLVEL_SAMPLING_FREQUENCY, sampling_freq);
    }
    else
    {
        printf("invalid sensor type\n");
    }
    fflush(stdout);
    return ret;
}

int Bmi088IioHandler::SetSensorScale(const SensorType sensor_type, const int scale)
{
    int ret = 0;

    if (sensor_type == SensorType::SENSOR_ACCEL)
    {
        ret = WriteSysfsInt(sensor_type, SYSFS_IN_ACCEL_SCALE, scale);
    }
    else if (sensor_type == SensorType::SENSOR_GYRO)
    {
        ret = WriteSysfsInt(sensor_type, SYSFS_IN_ANGLVEL_SCALE, scale);
    }
    else
    {
        printf("invalid sensor type\n");
    }
    fflush(stdout);
    return ret;
}
}  // namespace bmi088_imu