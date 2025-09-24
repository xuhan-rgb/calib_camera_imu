# 感知工具启动脚本

本目录包含了用于编译和运行感知工具的脚本。

## 脚本说明

### 1. 主启动脚本（推荐）
```bash
./start.sh
```
交互式菜单，可以选择编译或运行不同的组件。提供完整的用户界面和错误处理。

### 2. 编译脚本
```bash
./build_all.sh
```
编译所有项目（stereo_image_read 和 bmi088_imu）。自动清空build目录避免编译冲突。

### 3. 单独运行脚本
```bash
# 运行IMU节点
./run_imu.sh

# 运行立体相机节点
./run_stereo.sh

# 同时运行两个节点
./run_all.sh
```

### 4. 脚本功能对比

| 脚本 | 功能 | 特点 |
|------|------|------|
| `start.sh` | 交互式主菜单 | 用户友好，包含所有功能 |
| `build_all.sh` | 编译所有项目 | 简单直接，自动清理 |
| `run_imu.sh` | 运行IMU节点 | 支持参数配置，详细日志 |
| `run_stereo.sh` | 运行立体相机 | 支持相机参数配置 |
| `run_all.sh` | 同时运行两个节点 | 并行运行，统一管理 |

## 使用方法

### 快速开始
```bash
# 1. 首次使用：编译所有项目
./start.sh
# 选择选项1编译所有项目

# 2. 运行数据采集
./start.sh
# 选择选项4同时运行IMU和立体相机节点
```

### 详细使用

1. **编译项目**：
   ```bash
   # 方法1：使用交互式菜单
   ./start.sh
   # 选择选项1
   
   # 方法2：直接编译
   ./build_all.sh
   ```

2. **运行IMU节点**（数据将保存到imu_data.csv）：
   ```bash
   # 方法1：使用交互式菜单
   ./start.sh
   # 选择选项2
   
   # 方法2：直接运行
   ./run_imu.sh
   
   # 方法3：带参数运行
   ./run_imu.sh --verbose
   ```

3. **运行立体相机节点**：
   ```bash
   # 方法1：使用交互式菜单
   ./start.sh
   # 选择选项3
   
   # 方法2：直接运行
   ./run_stereo.sh
   
   # 方法3：带参数运行
   ./run_stereo.sh --device /dev/video0 --fps 30 --width 1920 --height 1080
   ```

4. **同时运行两个节点**：
   ```bash
   # 方法1：使用交互式菜单
   ./start.sh
   # 选择选项4
   
   # 方法2：直接运行
   ./run_all.sh
   
   # 方法3：带参数运行
   ./run_all.sh --device /dev/video0 --fps 30 --log-dir ./my_logs
   ```

## 输出文件

- **IMU数据**：`imu_data.csv` - 包含时间戳、角速度和线性加速度数据
- **立体相机数据**：`./image_data/YYYY-MM-DD-HH-MM-SS/` 目录
  - 左图像：`cam0/data/` 目录
  - 右图像：`cam1/data/` 目录
- **日志文件**：`./logs/` 目录（仅在使用 `run_all.sh` 时）

## 数据格式

IMU数据CSV格式：
```
#timestamp [ns],w_RS_S_x [rad s^-1],w_RS_S_y [rad s^-1],w_RS_S_z [rad s^-1],a_RS_S_x [m s^-2],a_RS_S_y [m s^-2],a_RS_S_z [m s^-2]
1403636579758555392,-0.099134,-0.000147,-0.000234,0.414,0.001,-0.013
```

## 注意事项

- 确保已安装ROS2 Humble
- 确保有足够的权限访问硬件设备
- IMU数据会实时保存到CSV文件中
- 立体相机需要支持V4L2的设备
- 使用 `Ctrl+C` 停止运行中的节点
- 编译前会自动清空build目录，避免编译冲突

## 故障排除

### 常见问题

1. **权限问题**：
   ```bash
   # 如果无法访问IIO设备
   sudo chmod 666 /dev/iio:device*
   # 或者将用户添加到iio组
   sudo usermod -a -G iio $USER
   ```

2. **相机设备问题**：
   ```bash
   # 查看可用设备
   ls -la /dev/video*
   # 使用不同的设备
   ./run_stereo.sh --device /dev/video0
   ```

3. **编译问题**：
   ```bash
   # 清理并重新编译
   ./start.sh
   # 选择选项5清理编译文件
   # 然后选择选项1重新编译
   ```

4. **ROS2环境问题**：
   ```bash
   # 手动source ROS2环境
   source /opt/ros/humble/setup.bash
   ```

