#include <cv_bridge/cv_bridge.h>

#include <filesystem>
#include <iomanip>
#include <opencv2/opencv.hpp>
#include <rclcpp/rclcpp.hpp>
#include <sensor_msgs/msg/image.hpp>
#include <sstream>
#include <std_msgs/msg/header.hpp>

class StereoImageCaptureNode : public rclcpp::Node
{
public:
    StereoImageCaptureNode() : Node("stereo_image_capture_node"), frame_count_(0)
    {
        // 声明参数
        this->declare_parameter("device_path", "/dev/video20");
        this->declare_parameter("frame_rate", 20.0);
        this->declare_parameter("image_width", 2560);
        this->declare_parameter("image_height", 720);
        this->declare_parameter("save_path", "./image_data");
        this->declare_parameter("auto_save", true);
        this->declare_parameter("pixel_format", "MJPG");  // YUYV, MJPG, etc.
        this->declare_parameter("buffer_size", 1);
        this->declare_parameter("fourcc", "MJPG");

        // 获取参数
        std::string device_path  = this->get_parameter("device_path").as_string();
        double      frame_rate   = this->get_parameter("frame_rate").as_double();
        int         img_width    = this->get_parameter("image_width").as_int();
        int         img_height   = this->get_parameter("image_height").as_int();
        std::string save_path    = this->get_parameter("save_path").as_string();
        auto_save_               = this->get_parameter("auto_save").as_bool();
        std::string pixel_format = this->get_parameter("pixel_format").as_string();
        int         buffer_size  = this->get_parameter("buffer_size").as_int();
        std::string fourcc       = this->get_parameter("fourcc").as_string();

        // 创建保存目录
        // 获取当前的时间，构成新的数据目录2021-08-11-12-34-56这样的格式
        // auto              now      = std::chrono::system_clock::now();
        // std::time_t       now_time = std::chrono::system_clock::to_time_t(now);
        // std::tm*          now_tm   = std::localtime(&now_time);
        // std::stringstream ss;
        // ss << std::put_time(now_tm, "%Y-%m-%d-%H-%M-%S");
        // std::string timestamp_str = ss.str();
        // save_path += "/" + timestamp_str;
        // std::cout << "save_path: " << save_path << std::endl;
        createDirectories(save_path);

        // 初始化相机
        RCLCPP_INFO(this->get_logger(), "Opening camera device: %s", device_path.c_str());

        // 尝试使用V4L2后端
        cap_.open(device_path, cv::CAP_V4L2);

        if (!cap_.isOpened())
        {
            RCLCPP_ERROR(this->get_logger(), "Failed to open camera device: %s", device_path.c_str());
            RCLCPP_INFO(this->get_logger(), "Trying with default backend...");

            // 尝试提取设备编号
            if (device_path.find("/dev/video") != std::string::npos)
            {
                std::string num_str = device_path.substr(10);  // 移除"/dev/video"
                try
                {
                    int device_id = std::stoi(num_str);
                    cap_.open(device_id);
                }
                catch (...)
                {
                    RCLCPP_ERROR(this->get_logger(), "Invalid device path format");
                    return;
                }
            }

            if (!cap_.isOpened())
            {
                RCLCPP_ERROR(this->get_logger(), "Failed to open camera with any backend");
                return;
            }
        }

        // 设置FOURCC编码格式
        if (!fourcc.empty() && fourcc.length() == 4)
        {
            int fourcc_code = cv::VideoWriter::fourcc(fourcc[0], fourcc[1], fourcc[2], fourcc[3]);
            if (!cap_.set(cv::CAP_PROP_FOURCC, fourcc_code))
            {
                RCLCPP_WARN(this->get_logger(), "Failed to set FOURCC to %s", fourcc.c_str());
            }
            else
            {
                RCLCPP_INFO(this->get_logger(), "Set FOURCC to %s", fourcc.c_str());
            }
        }

        // 设置相机参数
        RCLCPP_INFO(this->get_logger(), "Configuring camera parameters...");

        // 设置分辨率
        if (!cap_.set(cv::CAP_PROP_FRAME_WIDTH, img_width))
        {
            RCLCPP_WARN(this->get_logger(), "Failed to set width to %d", img_width);
        }
        if (!cap_.set(cv::CAP_PROP_FRAME_HEIGHT, img_height))
        {
            RCLCPP_WARN(this->get_logger(), "Failed to set height to %d", img_height);
        }

        // 设置帧率
        if (!cap_.set(cv::CAP_PROP_FPS, frame_rate))
        {
            RCLCPP_WARN(this->get_logger(), "Failed to set FPS to %.1f", frame_rate);
        }

        // 设置缓冲区大小
        if (!cap_.set(cv::CAP_PROP_BUFFERSIZE, buffer_size))
        {
            RCLCPP_WARN(this->get_logger(), "Failed to set buffer size to %d", buffer_size);
        }

        // 获取实际设置的参数
        double actual_width  = cap_.get(cv::CAP_PROP_FRAME_WIDTH);
        double actual_height = cap_.get(cv::CAP_PROP_FRAME_HEIGHT);
        double actual_fps    = cap_.get(cv::CAP_PROP_FPS);
        double actual_fourcc = cap_.get(cv::CAP_PROP_FOURCC);

        // 解码FOURCC
        char fourcc_str[5];
        fourcc_str[0] = (char)(((int)actual_fourcc) & 0x000000FF);
        fourcc_str[1] = (char)((((int)actual_fourcc) & 0x0000FF00) >> 8);
        fourcc_str[2] = (char)((((int)actual_fourcc) & 0x00FF0000) >> 16);
        fourcc_str[3] = (char)((((int)actual_fourcc) & 0xFF000000) >> 24);
        fourcc_str[4] = '\0';

        RCLCPP_INFO(this->get_logger(), "Camera configuration:");
        RCLCPP_INFO(this->get_logger(), "  Resolution: %.0fx%.0f", actual_width, actual_height);
        RCLCPP_INFO(this->get_logger(), "  FPS: %.1f", actual_fps);
        RCLCPP_INFO(this->get_logger(), "  FOURCC: %s", fourcc_str);

        // 验证分辨率
        if (actual_width != img_width || actual_height != img_height)
        {
            RCLCPP_WARN(this->get_logger(), "Warning: Requested resolution %dx%d, got %.0fx%.0f", img_width, img_height,
                        actual_width, actual_height);
        }

        // 创建图像发布器
        left_image_pub_  = this->create_publisher<sensor_msgs::msg::Image>("/camera_left/image_raw", 10);
        right_image_pub_ = this->create_publisher<sensor_msgs::msg::Image>("/camera_right/image_raw", 10);

        // 创建定时器
        if (auto_save_)
        {
            auto timer_period = std::chrono::milliseconds(static_cast<int>(1000.0 / frame_rate));
            timer_ = this->create_wall_timer(timer_period, std::bind(&StereoImageCaptureNode::captureAndSave, this));
            RCLCPP_INFO(this->get_logger(), "Auto save mode enabled at %.1f Hz", frame_rate);
        }
        else
        {
            RCLCPP_INFO(this->get_logger(), "Manual save mode enabled");
        }

        // 预热相机
        RCLCPP_INFO(this->get_logger(), "Warming up camera...");
        cv::Mat temp_frame;
        for (int i = 0; i < 5; i++)
        {
            cap_.read(temp_frame);
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        }

        RCLCPP_INFO(this->get_logger(), "Stereo image capture node initialized successfully");
    }

    ~StereoImageCaptureNode()
    {
        if (cap_.isOpened())
        {
            cap_.release();
        }
    }

private:
    void createDirectories(const std::string& base_path)
    {
        try
        {
            std::filesystem::create_directories(base_path + "/cam0/data");
            std::filesystem::create_directories(base_path + "/cam1/data");

            cam0_path_ = base_path + "/cam0/data/";
            cam1_path_ = base_path + "/cam1/data/";

            RCLCPP_INFO(this->get_logger(), "Created directories:");
            RCLCPP_INFO(this->get_logger(), "  Left images:  %s", cam0_path_.c_str());
            RCLCPP_INFO(this->get_logger(), "  Right images: %s", cam1_path_.c_str());
        }
        catch (const std::exception& e)
        {
            RCLCPP_ERROR(this->get_logger(), "Failed to create directories: %s", e.what());
        }
    }

    std::string generateTimestampFileName(const rclcpp::Time& timestamp = rclcpp::Time())
    {
        uint64_t timestamp_ns;

        if (timestamp.nanoseconds() > 0)
        {
            // 使用传入的时间戳
            timestamp_ns = timestamp.nanoseconds();
        }
        else
        {
            // 获取当前时间点
            auto now     = std::chrono::high_resolution_clock::now();
            timestamp_ns = std::chrono::duration_cast<std::chrono::nanoseconds>(now.time_since_epoch()).count();
        }

        std::stringstream ss;
        ss << timestamp_ns << ".jpg";
        return ss.str();
    }

    void captureAndSave()
    {
        cv::Mat full_frame;

        // 读取图像
        if (!cap_.read(full_frame))
        {
            RCLCPP_WARN_THROTTLE(this->get_logger(), *this->get_clock(), 1000, "Failed to capture frame");
            return;
        }

        if (full_frame.empty())
        {
            RCLCPP_WARN_THROTTLE(this->get_logger(), *this->get_clock(), 1000, "Captured empty frame");
            return;
        }

        // 转换为灰度图像
        cv::Mat gray_frame;
        if (full_frame.channels() == 3)
        {
            cv::cvtColor(full_frame, gray_frame, cv::COLOR_BGR2GRAY);
        }
        else if (full_frame.channels() == 1)
        {
            gray_frame = full_frame.clone();
        }
        else if (full_frame.channels() == 4)
        {
            cv::cvtColor(full_frame, gray_frame, cv::COLOR_BGRA2GRAY);
        }
        else
        {
            RCLCPP_WARN(this->get_logger(), "Unsupported image format with %d channels", full_frame.channels());
            return;
        }

        // 验证图像尺寸并分割左右图像
        if (gray_frame.cols < 2560 || gray_frame.rows < 720)
        {
            RCLCPP_WARN_THROTTLE(this->get_logger(), *this->get_clock(), 1000,
                                 "Image size %dx%d is smaller than expected 2560x720", gray_frame.cols,
                                 gray_frame.rows);
        }

        // 获取当前时间戳
        auto current_time = this->now();

        // 分割左右图像（假设左右并排）
        int     half_width = gray_frame.cols / 2;
        cv::Mat left_gray  = gray_frame(cv::Rect(0, 0, half_width, gray_frame.rows));
        cv::Mat right_gray = gray_frame(cv::Rect(half_width, 0, half_width, gray_frame.rows));

        // 发布左视图像
        auto left_msg             = cv_bridge::CvImage(std_msgs::msg::Header(), "mono8", left_gray).toImageMsg();
        left_msg->header.stamp    = current_time;
        left_msg->header.frame_id = "camera_left";
        try
        {
            left_image_pub_->publish(*left_msg);
            if (frame_count_ % 50 == 0)
            {
                RCLCPP_INFO(this->get_logger(), "Left image published successfully - timestamp: %ld.%09ld",
                            current_time.seconds(), current_time.nanoseconds() % 1000000000);
            }
        }
        catch (const std::exception& e)
        {
            RCLCPP_ERROR(this->get_logger(), "Failed to publish left image: %s", e.what());
        }

        // 发布右视图像
        auto right_msg             = cv_bridge::CvImage(std_msgs::msg::Header(), "mono8", right_gray).toImageMsg();
        right_msg->header.stamp    = current_time;
        right_msg->header.frame_id = "camera_right";
        try
        {
            right_image_pub_->publish(*right_msg);
            if (frame_count_ % 50 == 0)
            {
                RCLCPP_INFO(this->get_logger(), "Right image published successfully - timestamp: %ld.%09ld",
                            current_time.seconds(), current_time.nanoseconds() % 1000000000);
            }
        }
        catch (const std::exception& e)
        {
            RCLCPP_ERROR(this->get_logger(), "Failed to publish right image: %s", e.what());
        }

        // 生成文件名（使用相同的时间戳）
        std::string filename = generateTimestampFileName(current_time);

        try
        {
            // 保存左侧图像到cam0/data
            std::string left_filepath = cam0_path_ + filename;
            if (!cv::imwrite(left_filepath, left_gray))
            {
                RCLCPP_ERROR(this->get_logger(), "Failed to save left image: %s", left_filepath.c_str());
                return;
            }

            // 保存右侧图像到cam1/data
            std::string right_filepath = cam1_path_ + filename;
            if (!cv::imwrite(right_filepath, right_gray))
            {
                RCLCPP_ERROR(this->get_logger(), "Failed to save right image: %s", right_filepath.c_str());
                return;
            }

            frame_count_++;

            if (frame_count_ % 50 == 0)
            {  // 每50帧打印一次信息
                RCLCPP_INFO(this->get_logger(), "Saved frame %06d - Size: %dx%d + %dx%d", frame_count_, left_gray.cols,
                            left_gray.rows, right_gray.cols, right_gray.rows);
            }
        }
        catch (const cv::Exception& e)
        {
            RCLCPP_ERROR(this->get_logger(), "OpenCV exception: %s", e.what());
        }
    }

private:
    // 成员变量
    rclcpp::TimerBase::SharedPtr                          timer_;
    rclcpp::Publisher<sensor_msgs::msg::Image>::SharedPtr left_image_pub_;
    rclcpp::Publisher<sensor_msgs::msg::Image>::SharedPtr right_image_pub_;
    cv::VideoCapture                                      cap_;

    std::string cam0_path_;
    std::string cam1_path_;

    std::string timestamp_format_ = "nanoseconds";

    int  frame_count_;
    bool auto_save_;
};

int main(int argc, char** argv)
{
    rclcpp::init(argc, argv);

    auto node = std::make_shared<StereoImageCaptureNode>();

    try
    {
        rclcpp::spin(node);
    }
    catch (const std::exception& e)
    {
        RCLCPP_ERROR(node->get_logger(), "Exception in main: %s", e.what());
    }

    rclcpp::shutdown();
    return 0;
}