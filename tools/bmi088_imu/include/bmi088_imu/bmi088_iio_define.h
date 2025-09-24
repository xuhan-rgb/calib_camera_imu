#ifndef BMI088_IIO_DEFINE_H
#define BMI088_IIO_DEFINE_H

#include <cstdint>
#include <string>

inline const std::string IIO_DEVICE = "/dev/";
inline const std::string IIO_DEVICE_ACCEL = "iio:device0";
inline const std::string IIO_DEVICE_GYRO = "iio:device2";

inline const uint32_t IIO_ACCL_BUFFER_LENGTH = 8;
inline const uint32_t IIO_GYRO_BUFFER_LENGTH = 7;
inline const uint32_t IIO_TEMP_BUFFER_LENGTH = 7;

inline const std::string SYSFS_PATH = "/sys/bus/iio/devices/";
inline const std::string SYSFS_NAME = "name";
inline const std::string SYSFS_BUFFER_ENABLE = "buffer/enable";
inline const std::string SYSFS_BUFFER_LENGTH = "buffer/length";
inline const std::string SYSFS_BUFFER_WATERMARK = "buffer/watermark";
inline const std::string SYSFS_BUFFER_DATA_AVAILABLE = "buffer/data_available";
inline const std::string SYSFS_SCAN_ELEMENTS_X_EN = "scan_elements/in_anglvel_x_en";
inline const std::string SYSFS_SCAN_ELEMENTS_Y_EN = "scan_elements/in_anglvel_y_en";
inline const std::string SYSFS_SCAN_ELEMENTS_Z_EN = "scan_elements/in_anglvel_z_en";
inline const std::string SYSFS_SCAN_ELEMENTS_TIMESTAMP_EN = "scan_elements/in_timestamp_en";
inline const std::string SYSFS_SCAN_ELEMENTS_X_INDEX = "scan_elements/in_anglvel_x_index";
inline const std::string SYSFS_SCAN_ELEMENTS_Y_INDEX = "scan_elements/in_anglvel_y_index";
inline const std::string SYSFS_SCAN_ELEMENTS_Z_INDEX = "scan_elements/in_anglvel_z_index";
inline const std::string SYSFS_SCAN_ELEMENTS_TIMESTAMP_INDEX = "scan_elements/in_timestamp_index";
inline const std::string SYSFS_SCAN_ELEMENTS_X_TYPE = "scan_elements/in_anglvel_x_type";
inline const std::string SYSFS_SCAN_ELEMENTS_Y_TYPE = "scan_elements/in_anglvel_y_type";
inline const std::string SYSFS_SCAN_ELEMENTS_Z_TYPE = "scan_elements/in_anglvel_z_type";
inline const std::string SYSFS_SCAN_ELEMENTS_TIMESTAMP_TYPE = "scan_elements/in_timestamp_type";
inline const std::string SYSFS_SAMPLING_FREQUENCY_AVAILABLE = "sampling_frequency_available";
inline const std::string SYSFS_IN_ANGLVEL_SAMPLING_FREQUENCY = "in_anglvel_sampling_frequency";
inline const std::string SYSFS_IN_ANGLVEL_FILTER_LOW_PASS_3DB_FREQUENCY = "in_anglvel_filter_low_3db_frequency";
inline const std::string SYSFS_IN_ANGLVEL_SCALE = "in_anglvel_scale";
inline const std::string SYSFS_IN_ANGLVEL_SCALE_AVAILABLE = "in_anglvel_scale_available";
inline const std::string SYSFS_IN_ANGLVEL_X_RAW = "in_anglvel_x_raw";
inline const std::string SYSFS_IN_ANGLVEL_Y_RAW = "in_anglvel_y_raw";
inline const std::string SYSFS_IN_ANGLVEL_Z_RAW = "in_anglvel_z_raw";
inline const std::string SYSFS_IN_TEMP_RAW = "in_temp_raw";
inline const std::string SYSFS_IN_TEMP_OFFSET = "in_temp_offset";
inline const std::string SYSFS_IN_TEMP_SCALE = "in_temp_scale";
inline const std::string SYSFS_IN_MOUNT_MATRIX = "in_mount_matrix";
inline const std::string SYSFS_IN_ACCEL_SCALE = "in_accel_scale";
inline const std::string SYSFS_IN_ACCEL_X_RAW = "in_accel_x_raw";
inline const std::string SYSFS_IN_ACCEL_Y_RAW = "in_accel_y_raw";
inline const std::string SYSFS_IN_ACCEL_Z_RAW = "in_accel_z_raw";
inline const std::string SYSFS_IN_ACCEL_SAMPLING_FREQUENCY = "in_accel_sampling_frequency";
inline const std::string SYSFS_IN_ACCEL_SAMPLING_FREQUENCY_AVAILABLE = "in_accel_sampling_frequency_available";

struct Imu
{
    double timestamp;
    double accl[3];
    double anglvel[3];
    double temp;
};

enum class SensorType
{
    SENSOR_ACCEL,
    SENSOR_GYRO,
    SENSOR_NUM
};

#endif