#include <chrono>
#include <cstdio>
#include <fstream>
#include <iomanip>
#include <string>

#include "bmi088_iio_handler.h"
#include "rclcpp/rclcpp.hpp"
#include "sensor_msgs/msg/imu.hpp"

using namespace std::chrono_literals;

namespace bmi088_imu
{
// 定义节点类；
class ImuNode : public rclcpp::Node
{
public:
    ImuNode() : Node("imu_node")
    {
        // Declare parameter for CSV file path
        this->declare_parameter<std::string>("csv_file_path", "imu_data.csv");

        timer_              = this->create_wall_timer(5ms, std::bind(&ImuNode::TimerCallback, this));
        imu_pub_            = this->create_publisher<sensor_msgs::msg::Imu>("/imu/data_raw", 100);
        bmi088_iio_handler_ = std::make_unique<Bmi088IioHandler>();

        // Get CSV file path from parameter
        std::string csv_file_path = this->get_parameter("csv_file_path").as_string();

        // Initialize CSV file
        csv_file_.open(csv_file_path, std::ios::out);
        if (csv_file_.is_open())
        {
            // Write CSV header
            csv_file_ << "#timestamp [ns],w_RS_S_x [rad s^-1],w_RS_S_y [rad s^-1],w_RS_S_z [rad s^-1],a_RS_S_x [m "
                         "s^-2],a_RS_S_y [m s^-2],a_RS_S_z [m s^-2]\n";
            csv_file_.flush();

            RCLCPP_INFO(this->get_logger(), "CSV file opened: %s", csv_file_path.c_str());
        }
        else
        {
            RCLCPP_ERROR(this->get_logger(), "Failed to open CSV file: %s", csv_file_path.c_str());
        }
    }
    ~ImuNode()
    {
        if (csv_file_.is_open())
        {
            csv_file_.close();
        }
    }

private:
    void TimerCallback()
    {
        Imu                   imu_msg = bmi088_iio_handler_->GetImu();
        sensor_msgs::msg::Imu imu;
        imu.header.stamp = this->now();

        geometry_msgs::msg::Vector3 vec3;
        vec3.x                  = imu_msg.accl[0];
        vec3.y                  = imu_msg.accl[1];
        vec3.z                  = imu_msg.accl[2];
        imu.linear_acceleration = vec3;

        vec3.x               = imu_msg.anglvel[0];
        vec3.y               = imu_msg.anglvel[1];
        vec3.z               = imu_msg.anglvel[2];
        imu.angular_velocity = vec3;

        imu_pub_->publish(imu);

        // Write to CSV file
        if (csv_file_.is_open())
        {
            // Convert timestamp to nanoseconds
            auto timestamp_ns = imu.header.stamp.sec * 1000000000LL + imu.header.stamp.nanosec;

            // Write data in the specified format
            csv_file_ << timestamp_ns << "," << std::fixed << std::setprecision(6) << imu_msg.anglvel[0] << ","
                      << imu_msg.anglvel[1] << "," << imu_msg.anglvel[2] << "," << imu_msg.accl[0] << ","
                      << imu_msg.accl[1] << "," << imu_msg.accl[2] << "\n";
            csv_file_.flush();
        }
    }

private:
    rclcpp::TimerBase::SharedPtr                        timer_;
    rclcpp::Publisher<sensor_msgs::msg::Imu>::SharedPtr imu_pub_;
    std::unique_ptr<Bmi088IioHandler>                   bmi088_iio_handler_;
    std::ofstream                                       csv_file_;
};
}  // namespace bmi088_imu

int main(int argc, char** argv)
{
    // 初始化 ROS2 客户端；
    rclcpp::init(argc, argv);

    // 调用spin函数,并传入节点对象指针。
    rclcpp::spin(std::make_shared<bmi088_imu::ImuNode>());

    // 释放资源；
    rclcpp::shutdown();

    return 0;
}
